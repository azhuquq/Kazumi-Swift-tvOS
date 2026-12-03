import Foundation

/// Public play-permission API observed in Sorani's own frontend. No login/token synthesis.
struct TVSoraniAdapter: Sendable {
    func resolve(page: TVMediaPage, plugin: Plugin, cookies: TVCookieJar) async throws -> URL? {
        guard plugin.name == "sorani", page.url.host == "www.sorani.net" else { return nil }
        func capture(_ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: page.text, range: NSRange(page.text.startIndex..., in: page.text)),
                  let range = Range(match.range(at: 1), in: page.text) else { return nil }
            return String(page.text[range])
        }
        guard let id = capture(#"episodeId:(\d+),episodeName:"#), Int(id) != nil,
              let line = capture(#"selectedLineCode:"([A-Za-z0-9_-]+)""#) else { return nil }
        // Fixed API origin/path. Untrusted SSR data cannot redirect credentialed requests elsewhere.
        let base = URL(string: "https://api.sorani.cc/sorani-cms")!
        var components = URLComponents(url: base.appendingPathComponent("api/video/episode/\(id)/play"), resolvingAgainstBaseURL: true)!
        components.queryItems = [URLQueryItem(name: "lineCode", value: line)]
        let network = TVJavaScriptNetworkBridge(policy: TVJavaScriptNetworkPolicy(origins: [TVJavaScriptNetworkPolicy.origin(base)]), cookies: cookies)
        let response = try await network.request(components.url!, headers: ["Accept": "application/json", "User-Agent": plugin.userAgent,
            "Referer": page.url.absoluteString, "Origin": "https://www.sorani.net"])
        guard let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any] else { throw TVJavaScriptError.invalidResult }
        let code = object["code"] as? Int ?? response.status
        TVTrace.log(plugin.name, "native-play-api", "http=\(response.status) code=\(code)")
        if response.status == 429 || code == 429 { throw TVJavaScriptError.rateLimited }
        if response.status == 401 || code == 401 { throw TVMediaError.loginRequired }
        guard (200..<300).contains(response.status), object["success"] as? Bool == true || code == 200,
              let data = object["data"] as? [String: Any] else { throw TVJavaScriptError.blocked("sorani play API code=\(code)") }
        guard data["canPlay"] as? Bool == true else { throw TVJavaScriptError.permissionDenied("sorani") }
        guard let raw = data["playUrl"] as? String, let url = TVMediaDocument.webURL(raw) else { throw TVJavaScriptError.invalidResult }
        return url
    }
}
