import Foundation

/// Calls the provider's existing playback API on-device, using only credentials in its installed rule.
/// No new resolver service, browser service, account creation or authentication bypass.
struct TVXfdmNextAdapter: Sendable {
    func resolve(page: TVMediaPage, plugin: Plugin, cookies: TVCookieJar) async throws -> URL? {
        guard plugin.name == "xfdmnext", page.url.host == "next.xifanacg.com",
              let episode = page.url.pathComponents.last.flatMap(Int.init), episode > 0,
              let api = URL(string: plugin.chapterApiConfig.request.url), api.scheme == "https", api.host == "api.xifanacg.com" else { return nil }
        let pattern = #"\\?"initialSourceId\\?":(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: page.text, range: NSRange(page.text.startIndex..., in: page.text)),
              let range = Range(match.range(at: 1), in: page.text), let source = Int(page.text[range]), source > 0 else { return nil }
        let endpoint = URL(string: "https://api.xifanacg.com/functions/v1/issue-web-playback")!
        let network = TVJavaScriptNetworkBridge(policy: TVJavaScriptNetworkPolicy(origins: [TVJavaScriptNetworkPolicy.origin(endpoint)]), cookies: cookies)
        var headers = ["Content-Type": "application/json", "Accept": "application/json", "Origin": "https://next.xifanacg.com",
                       "Referer": page.url.absoluteString, "User-Agent": plugin.userAgent]
        for (key, value) in plugin.chapterApiConfig.request.headers where ["authorization", "apikey"].contains(key.lowercased()) {
            if let text = value.stringValue { headers[key] = text }
        }
        let body = try JSONSerialization.data(withJSONObject: ["action": "fallback", "episode_id": episode, "source_id": source])
        let response = try await network.request(endpoint, method: "POST", headers: headers, body: body)
        let object = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any] ?? [:]
        let reason = object["error"] as? String ?? "unknown"
        let recognized = Set(["unauthorized", "unauthenticated", "not_signed_in", "forbidden", "membership_required", "not_found", "rate_limited", "unknown"])
        let safeReason = recognized.contains(reason) ? reason : "provider_error"
        TVTrace.log(plugin.name, "native-play-api", "http=\(response.status) result=\(safeReason)")
        if response.status == 429 || reason == "rate_limited" { throw TVJavaScriptError.rateLimited }
        if response.status == 401 || ["unauthorized", "unauthenticated", "not_signed_in"].contains(reason) { throw TVMediaError.loginRequired }
        guard (200..<300).contains(response.status), object["ok"] as? Bool == true,
              let raw = object["url"] as? String, let url = TVMediaDocument.webURL(raw) else {
            throw TVJavaScriptError.blocked("xfdmnext play API \(response.status) / \(safeReason)")
        }
        return url
    }
}
