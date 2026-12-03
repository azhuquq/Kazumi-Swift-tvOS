import Foundation
import Fuzi

enum TVMediaError: LocalizedError {
    case invalidURL, mediaMissing, noEpisodes, javaScriptRequired(String), loginRequired, captchaRequired, http(Int)
    case responseTooLarge, navigationLimit, opaquePlayerProtocol(String)
    var errorDescription: String? {
        switch self {
        case .invalidURL: "媒体地址无效：只接受 HTTP / HTTPS。"
        case .mediaMissing: "媒体 URL 无法取得：页面没有可识别的静态媒体。尚不能断定需要 JavaScript。"
        case .noEpisodes: "章节解析失败：来源没有返回有效集数。"
        case .javaScriptRequired(let host): "需要网页 JavaScript / DOM：\(host)。当前不提供浏览器运行环境。"
        case .opaquePlayerProtocol(let host): "媒体解析协议尚未支持：\(host) 仅提供不透明播放器参数，需要专用 HTTP 协议解析；不能由此认定必须使用 WebKit。"
        case .loginRequired: "需要登录：播放页返回 HTTP 401。"
        case .captchaRequired: "需要 CAPTCHA / 浏览器验证：播放页返回验证挑战。"
        case .http(let status): "网络请求失败：播放页返回 HTTP \(status)。"
        case .responseTooLarge: "播放页超过 2 MiB 安全解析上限。"
        case .navigationLimit: "静态 iframe / 播放配置跳转循环，或超过 6 层解析上限。"
        }
    }
}

struct TVStaticMediaResolver: Sendable {
    let client: TVMediaPageClient
    init(client: TVMediaPageClient = TVMediaPageClient()) { self.client = client }

    func resolve(plugin: Plugin, raw: String, title: String, episode: String) async throws -> TVPlaybackRequest {
        guard let page = TVMediaDocument.webURL(EpisodeURL.normalize(baseUrl: plugin.baseUrl, raw: raw)) else { throw TVMediaError.invalidURL }
        var headers = plugin.buildHttpHeaders().reduce(into: [String: String]()) { $0[$1.key.lowercased()] = $1.value }
        if let ua = PluginCookieStore.shared.userAgent(for: plugin.name), !ua.isEmpty { headers["user-agent"] = ua }
        var next = page, parent = URL(string: plugin.baseUrl) ?? page
        var visited: Set<URL> = []
        do {
            for depth in 0..<6 {
                try Task.checkCancellation()
                guard visited.insert(next).inserted else { throw TVMediaError.navigationLimit }
                var media = TVMediaDocument.directMedia(next)
                if media == nil {
                    var fields = headers
                    if fields["referer"] == nil { fields["referer"] = parent.absoluteString }
                    let response = try await client.get(next, plugin: plugin, headers: fields)
                    let document = response.isMedia ? nil : try TVMediaDocument(text: response.text, page: response.url)
                    TVTrace.log(plugin.name, "static-parse", "depth=\(depth) mediaExists=\(response.isMedia || document?.media != nil) nextPage=\(document?.nextPage != nil)")
                    media = response.isMedia ? response.url : document?.media
                    parent = response.url
                    if media == nil {
                        if let destination = document?.nextPage { next = destination; continue }
                        if document?.hasOpaqueProtocol == true { throw TVMediaError.opaquePlayerProtocol(response.url.host ?? "播放器") }
                        throw TVMediaError.mediaMissing
                    }
                }
                if let media {
                    if headers["referer"] == nil { headers["referer"] = parent.absoluteString }
                    let cookie = client.cookieHeader(for: media, plugin: plugin)
                    if !cookie.isEmpty { headers["cookie"] = cookie }
                    TVTrace.log(plugin.name, "resolved", "mediaExists=true host=\(media.host ?? "unknown") depth=\(depth)")
                    return TVPlaybackRequest(url: media, httpHeaders: headers, title: title, episodeName: episode)
                }
            }
            throw TVMediaError.navigationLimit
        } catch {
            TVTrace.log(plugin.name, "resolve-failed", "mediaExists=false reason=\(error.localizedDescription)")
            throw error
        }
    }
}

/// Data extraction only. Never evaluate remote JavaScript or search arbitrary URLs in scripts.
/// Recognized player constructors must contain a literal media URL; variables/functions do not qualify.
struct TVMediaDocument {
    var media: URL?
    var nextPage: URL?
    var hasOpaqueProtocol = false

    init(text: String, page: URL) throws {
        if let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) {
            for value in Self.mediaValues(json, depth: 0) {
                guard let url = Self.webURL(value, relativeTo: page) else { continue }
                if let direct = Self.directMedia(url) { media = direct; return }
                if nextPage == nil { nextPage = url }
            }
            return
        }
        guard !text.isEmpty else { return }
        let html = try HTMLDocument(string: text)
        let base = html.firstChild(xpath: "//base[@href]")?.attr("href").flatMap { Self.webURL($0, relativeTo: page) } ?? page
        for node in html.xpath("//video[@src] | //video/source[@src] | //iframe[@src] | //iframe[@data-src]") {
            guard let raw = [node.attr("src"), node.attr("data-src")].compactMap({ $0 }).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  let url = Self.webURL(raw, relativeTo: base) else { continue }
            if let direct = Self.directMedia(url) { media = direct; return }
            if nextPage == nil { nextPage = url }
        }
        for script in html.xpath("//script[not(@src)]") {
            let source = script.stringValue
            if let json = Self.playerJSON(source), let raw = json["url"] as? String {
                let encoding = (json["encrypt"] as? NSNumber)?.intValue ?? Int(json["encrypt"] as? String ?? "0") ?? 0
                var value: String? = raw
                if encoding == 2 {
                    let clean = raw.filter { !$0.isWhitespace }
                    let padded = clean + String(repeating: "=", count: (4 - clean.count % 4) % 4)
                    value = Data(base64Encoded: padded).flatMap { String(data: $0, encoding: .utf8) }
                }
                if encoding == 1 || encoding == 2 { value = value.flatMap { $0.removingPercentEncoding } }
                if [0, 1, 2].contains(encoding), let value, let url = Self.webURL(value, relativeTo: base),
                   value.hasPrefix("http") || value.hasPrefix("//") || value.hasPrefix("/") {
                    if let direct = Self.directMedia(url) { media = direct; return }
                    if nextPage == nil { nextPage = url }
                }
            }
            // Literal Artplayer/DPlayer config is data even though its surrounding page uses JS.
            for marker in Self.matches(#"new\s+(?:Artplayer|DPlayer)\s*\(\s*\{"#, source) {
                if Self.isCode(source, at: marker.lowerBound),
                   let object = Self.balancedObject(source, start: source.index(before: marker.upperBound)) {
                    for value in Self.literalValues(#"(?:\b(?:url|src)|["'](?:url|src)["'])\s*:\s*("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')(?=\s*[,}])"#, object) {
                        if let url = Self.webURL(value, relativeTo: base), let direct = Self.directMedia(url) { media = direct; return }
                    }
                }
            }
            for value in Self.literalValues(#"(?:\b(?:hls|Hls)\.loadSource\s*\(|\bvideo\.src\s*=\s*)("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')"#, source) {
                if let url = Self.webURL(value, relativeTo: base), let direct = Self.directMedia(url) { media = direct; return }
            }
        }
        hasOpaqueProtocol = text.contains("PlayConfig") && text.contains("Vurl") && text.contains("Ticket") && text.contains("Api")
    }

    static func webURL(_ raw: String, relativeTo base: URL? = nil) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: base)?.absoluteURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }

    static func directMedia(_ url: URL) -> URL? {
        let extensions = Set(["m3u8", "mpd", "mp4", "m4v", "mov", "mkv", "webm", "ts"])
        if extensions.contains(url.pathExtension.lowercased()) { return url }
        // Parse the original query BEFORE decoding its values, preserving embedded &token=….
        // MediaUtility's whole-URL decoding can split a nested signed URL at its ampersands.
        for item in URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems ?? []
        where ["url", "src", "video", "v"].contains(item.name.lowercased()) {
            if let value = item.value, let nested = webURL(value), extensions.contains(nested.pathExtension.lowercased()) { return nested }
        }
        return nil
    }

    private static func matches(_ pattern: String, _ text: String) -> [Range<String.Index>] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(32).compactMap { Range($0.range, in: text) }
    }

    private static func playerJSON(_ source: String) -> [String: Any]? {
        for marker in matches(#"\b(?:var|let|const)\s+player_[A-Za-z0-9_]+\s*=\s*\{"#, source) {
            if isCode(source, at: marker.lowerBound), let value = balancedObject(source, start: source.index(before: marker.upperBound)),
               let data = value.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return json }
        }
        return nil
    }

    private static func balancedObject(_ source: String, start: String.Index) -> String? {
        var depth = 0, quote: Character?, escaped = false
        for i in source[start...].indices {
            let c = source[i]
            if quote != nil {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == quote { quote = nil }
            } else if c == "\"" || c == "'" { quote = c }
            else if c == "{" { depth += 1 }
            else if c == "}" { depth -= 1; if depth == 0 { return String(source[start...i]) } }
        }
        return nil
    }

    private static func literalValues(_ pattern: String, _ source: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).prefix(32).compactMap { match in
            guard let start = Range(match.range, in: source)?.lowerBound, isCode(source, at: start) else { return nil }
            guard let range = Range(match.range(at: 1), in: source) else { return nil }
            let literal = String(source[range])
            if literal.first == "\"" { return (try? JSONSerialization.jsonObject(with: Data(literal.utf8), options: .fragmentsAllowed)) as? String }
            // Single-quoted static URLs: support only ordinary URL chars and escaped slash/quote.
            let inner = String(literal.dropFirst().dropLast())
            let clean = inner.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "\\'", with: "'")
            return clean.contains("\\") ? nil : clean
        }
    }

    /// Ignore commented-out examples and constructor text inside JS strings.
    private static func isCode(_ source: String, at target: String.Index) -> Bool {
        var i = source.startIndex, quote: Character?, escaped = false, line = false, block = false
        while i < target {
            let c = source[i], next = source.index(after: i)
            let following: Character? = next < target ? source[next] : nil
            if line { if c == "\n" { line = false } }
            else if block {
                if c == "*", following == "/" { block = false; i = next }
            } else if quote != nil {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == quote { quote = nil }
            } else if c == "/", following == "/" { line = true; i = next }
            else if c == "/", following == "*" { block = true; i = next }
            else if c == "\"" || c == "'" || c == "`" { quote = c }
            i = source.index(after: i)
        }
        return quote == nil && !line && !block
    }

    private static func mediaValues(_ value: Any, depth: Int) -> [String] {
        guard depth < 5 else { return [] }
        if let object = value as? [String: Any] {
            let names = Set(["url", "src", "file", "playurl", "play_url", "videourl", "video_url"])
            return object.sorted { $0.key < $1.key }.flatMap { key, value -> [String] in
                if names.contains(key.lowercased()), let text = value as? String { return [text] }
                return mediaValues(value, depth: depth + 1)
            }
        }
        return (value as? [Any])?.prefix(32).flatMap { mediaValues($0, depth: depth + 1) } ?? []
    }
}
