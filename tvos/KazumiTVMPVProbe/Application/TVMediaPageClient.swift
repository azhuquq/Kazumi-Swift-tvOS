import Foundation
import CoreFoundation

struct TVMediaPage: Sendable {
    let text: String
    let url: URL
    let isMedia: Bool
}

/// One in-memory cookie jar per resolution. No login-state persistence or browser emulation.
final class TVMediaPageClient: @unchecked Sendable {
    private let configuration: URLSessionConfiguration
    private let cookies: HTTPCookieStorage
    private let imported = NSLock()
    private var seeded: Set<String> = []

    init(configuration: URLSessionConfiguration = .ephemeral, jar: TVCookieJar? = nil) {
        self.configuration = configuration.copy() as! URLSessionConfiguration
        cookies = jar?.storage ?? configuration.httpCookieStorage ?? URLSessionConfiguration.ephemeral.httpCookieStorage!
        self.configuration.httpCookieStorage = cookies
        self.configuration.httpShouldSetCookies = true
        self.configuration.httpCookieAcceptPolicy = .always
        self.configuration.timeoutIntervalForRequest = 12
        self.configuration.timeoutIntervalForResource = 24
        KazumiNetworkPolicy.applyProxy(to: self.configuration)
    }

    private func seed(_ url: URL, plugin: Plugin) {
        imported.lock(); defer { imported.unlock() }
        for stored in PluginCookieStore.shared.cookies(pluginName: plugin.name, url: url.absoluteString) {
            let key = [plugin.name, stored.name, stored.domain, stored.path].joined(separator: "|")
            guard seeded.insert(key).inserted else { continue }
            var properties: [HTTPCookiePropertyKey: Any] = [.name: stored.name, .value: stored.value,
                .domain: stored.domain, .path: stored.path]
            if stored.isSecure == true { properties[.secure] = "TRUE" }
            if let cookie = HTTPCookie(properties: properties) { cookies.setCookie(cookie) }
        }
    }

    func cookieHeader(for url: URL, plugin: Plugin) -> String {
        seed(url, plugin: plugin)
        return HTTPCookie.requestHeaderFields(with: cookies.cookies(for: url) ?? [])["Cookie"] ?? ""
    }

    fileprivate func captureCookies(_ response: HTTPURLResponse) {
        guard let origin = response.url else { return }
        let fields = response.allHeaderFields.reduce(into: [String: String]()) { $0[String(describing: $1.key)] = String(describing: $1.value) }
        cookies.setCookies(HTTPCookie.cookies(withResponseHeaderFields: fields, for: origin), for: origin, mainDocumentURL: origin)
    }

    static func isMediaType(_ mime: String?) -> Bool {
        guard let mime = mime?.lowercased() else { return false }
        return mime.hasPrefix("video/") || mime.hasPrefix("audio/") ||
            ["application/vnd.apple.mpegurl", "application/x-mpegurl", "application/dash+xml"].contains(mime)
    }

    func get(_ url: URL, plugin: Plugin, headers: [String: String], allowExtensionHeuristic: Bool = true) async throws -> TVMediaPage {
        seed(url, plugin: plugin)
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        for (name, value) in headers where name.lowercased() != "cookie" { request.setValue(value, forHTTPHeaderField: name) }
        // Explicit caller Cookie is scoped to this first origin, never a cross-origin redirect.
        let cookie = cookieHeader(for: url, plugin: plugin)
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        else if let explicit = headers.first(where: { $0.key.lowercased() == "cookie" })?.value {
            request.setValue(explicit, forHTTPHeaderField: "Cookie")
        }
        TVTrace.log(plugin.name, "media-page", "request=\(TVTrace.safeURL(url.absoluteString))")
        let redirects = TVPageRedirects(plugin: plugin, client: self, cookies: cookies)
        let (bytes, response) = try await session.bytes(for: request, delegate: redirects)
        guard let http = response as? HTTPURLResponse else { throw TVMediaError.mediaMissing }
        captureCookies(http)
        TVTrace.log(plugin.name, "media-page", "http=\(http.statusCode) contentType=\(http.mimeType ?? "unknown")")
        if http.statusCode == 401 { throw TVMediaError.loginRequired }
        let extensionIsMedia = ["m3u8", "mpd", "mp4", "m4v", "mov", "mkv", "webm", "ts"].contains((http.url ?? url).pathExtension.lowercased())
        if (200..<300).contains(http.statusCode), Self.isMediaType(http.mimeType) || (allowExtensionHeuristic && extensionIsMedia) {
            // Headers are enough: do not download an entire extensionless MP4 to identify it.
            bytes.task.cancel()
            return TVMediaPage(text: "", url: response.url ?? url, isMedia: true)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2 * 1024 * 1024 else { throw TVMediaError.responseTooLarge }
            data.append(byte)
        }
        let html = Self.decode(data, charset: response.textEncodingName)
        if html.contains("cf-chl-") || html.contains("challenge-platform") { throw TVMediaError.captchaRequired }
        guard (200..<300).contains(http.statusCode) else { throw TVMediaError.http(http.statusCode) }
        return TVMediaPage(text: html, url: response.url ?? url, isMedia: false)
    }

    private static func decode(_ data: Data, charset: String?) -> String {
        if let charset {
            let code = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if code != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(code))) { return text }
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: gb)) ?? String(decoding: data, as: UTF8.self)
    }
}

private final class TVPageRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let plugin: Plugin
    let client: TVMediaPageClient
    let cookies: HTTPCookieStorage
    init(plugin: Plugin, client: TVMediaPageClient, cookies: HTTPCookieStorage) {
        self.plugin = plugin; self.client = client; self.cookies = cookies
    }

    static func sameOrigin(_ lhs: URL?, _ rhs: URL?) -> Bool {
        guard let lhs, let rhs else { return false }
        func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }
        return lhs.scheme?.lowercased() == rhs.scheme?.lowercased() && lhs.host?.lowercased() == rhs.host?.lowercased() && port(lhs) == port(rhs)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { completionHandler(nil); return }
        // Capture redirect Set-Cookie before constructing the next scoped request.
        client.captureCookies(response)
        var next = request
        if !Self.sameOrigin(response.url, url) {
            let permitted = Set(["user-agent", "accept", "accept-language", "range", "referer"])
            for name in next.allHTTPHeaderFields?.keys ?? Dictionary<String, String>().keys where !permitted.contains(name.lowercased()) {
                next.setValue(nil, forHTTPHeaderField: name)
            }
        }
        next.setValue(nil, forHTTPHeaderField: "Cookie")
        let scoped = client.cookieHeader(for: url, plugin: plugin)
        if !scoped.isEmpty { next.setValue(scoped, forHTTPHeaderField: "Cookie") }
        TVTrace.log(plugin.name, "redirect", "http=\(response.statusCode) to=\(TVTrace.safeURL(url.absoluteString))")
        completionHandler(next)
    }
}
