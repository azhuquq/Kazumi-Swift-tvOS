import Foundation

/// Resolution-scoped, memory-only. Never shares cookies between provider sessions.
final class TVCookieJar: @unchecked Sendable {
    let storage: HTTPCookieStorage
    init() { storage = URLSessionConfiguration.ephemeral.httpCookieStorage! }

    func capture(_ response: HTTPURLResponse) {
        guard let url = response.url else { return }
        let fields = response.allHeaderFields.reduce(into: [String: String]()) {
            $0[String(describing: $1.key)] = String(describing: $1.value)
        }
        storage.setCookies(HTTPCookie.cookies(withResponseHeaderFields: fields, for: url), for: url, mainDocumentURL: url)
    }

    func header(for url: URL) -> String {
        let cookies = (storage.cookies(for: url) ?? []).filter { $0.expiresDate.map { $0 > Date() } ?? true }
        return HTTPCookie.requestHeaderFields(with: cookies)["Cookie"] ?? ""
    }

    func seed(plugin: Plugin, url: URL) {
        for value in PluginCookieStore.shared.cookies(pluginName: plugin.name, url: url.absoluteString) {
            var fields: [HTTPCookiePropertyKey: Any] = [.name: value.name, .value: value.value, .domain: value.domain, .path: value.path]
            if value.isSecure == true { fields[.secure] = "TRUE" }
            if let cookie = HTTPCookie(properties: fields) { storage.setCookie(cookie) }
        }
    }
}
