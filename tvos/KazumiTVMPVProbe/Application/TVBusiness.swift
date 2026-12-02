import Foundation
import Observation
import Fuzi

/// TV orchestration only. Requests, JSON/API/XPath parsing and models remain upstream.
@MainActor @Observable
final class TVRulesStore {
    private(set) var plugins: [Plugin] = []
    var notice = ""
    private(set) var revision = 0
    private let storageKey = "kazumiTV.rules.v1"

    init() {
        if let raw = UserDefaults.standard.string(forKey: storageKey) {
            plugins = PluginImportParser.parse(raw).plugins
        } else if let url = Bundle.main.url(forResource: "kazumi-seed-rules", withExtension: "json"),
                  let raw = try? String(contentsOf: url, encoding: .utf8) {
            plugins = PluginImportParser.parse(raw).plugins
        }
    }

    func install(_ plugin: Plugin) {
        guard !plugin.requiresNewerClient else { notice = "此规则需要更新版本的规则引擎"; return }
        plugins.removeAll { $0.id == plugin.id }
        plugins.append(plugin)
        save()
        notice = "已安装 \(plugin.name)"
    }

    func remove(_ plugin: Plugin) {
        plugins.removeAll { $0.id == plugin.id }
        save()
        notice = "已移除 \(plugin.name)"
    }
    func importText(_ raw: String) {
        let parsed = PluginImportParser.parse(raw)
        for plugin in parsed.plugins { install(plugin) }
        notice = "已导入 \(parsed.plugins.count) 个来源" + (parsed.failures.isEmpty ? "" : "；" + parsed.failures.joined(separator: "；"))
    }
    private func save() {
        revision += 1
        UserDefaults.standard.set(JSONValue.array(plugins.map { $0.toJSON() }).serialized(pretty: false), forKey: storageKey)
    }
}

@MainActor @Observable
final class TVBrowseModel {
    var items: [BangumiItem] = []
    var loading = false
    var error: String?
    var searched = false
    var canLoadMore = false
    private var offset = 0
    private var currentQuery = ""

    func home() async {
        guard items.isEmpty, !loading else { return }
        loading = true; error = nil
        let result = await BangumiAPI.trends(limit: 20)
        guard !Task.isCancelled else { loading = false; return }
        if let result { items = result }
        else { error = "首页暂时无法加载，请检查网络后重试。" }
        loading = false
    }

    func search(_ query: String, more: Bool = false) async {
        guard !loading else { return }
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        if !more { items = []; offset = 0; currentQuery = input; canLoadMore = false }
        let filter = SearchParser(currentQuery).toFilterState()
        loading = true; error = nil; searched = true
        defer { loading = false }
        if let id = Int(filter.id) {
            let item = await BangumiAPI.info(id: id)
            guard !Task.isCancelled else { return }
            if let item { items = [item] } else { error = "无法加载该 Bangumi ID。" }
            return
        }
        let range = filter.effectiveDateRange.map { [$0.start, $0.end] }
        let rank = filter.rankRange.map { r in [r.min.map { ">=\($0)" }, r.max.map { "<=\($0)" }].compactMap { $0 } }
        let score = filter.scoreRange.map { r in [r.min.map { ">=\($0)" }, r.max.map { "<=\($0)" }].compactMap { $0 } }
        let page = await BangumiAPI.search(keyword: filter.keyword, tags: filter.tags, limit: 20, offset: offset,
                                           sort: filter.sort, airDateRange: range, rankFilter: rank,
                                           scoreFilter: score, weekdays: filter.weekdays)
        guard !Task.isCancelled else { return }
        guard let page else { error = "搜索请求失败，请检查网络后重试。"; return }
        let known = Set(items.map(\.id))
        items += page.items.filter { !known.contains($0.id) }
        offset += page.rawCount
        canLoadMore = page.rawCount >= 20
    }
}

struct TVSourceResult: Identifiable, Sendable {
    let plugin: Plugin
    var matches: [SearchItem] = []
    var status = "等待搜索"
    var id: String { plugin.id }
}

@MainActor @Observable
final class TVSourceModel {
    var results: [TVSourceResult] = []
    var loading = false

    func search(plugins: [Plugin], keyword: String) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        results = plugins.map { TVSourceResult(plugin: $0, status: "正在搜索…") }
        // Bound site concurrency without importing the iOS CAPTCHA coordinator.
        for start in stride(from: 0, to: plugins.count, by: 4) {
            guard !Task.isCancelled else { return }
            let batch = Array(plugins[start..<min(start + 4, plugins.count)])
            await withTaskGroup(of: TVSourceResult.self) { group in
                for plugin in batch {
                    group.addTask {
                        if plugin.requiresNewerClient { return TVSourceResult(plugin: plugin, status: "暂不支持：规则版本过新") }
                        do {
                            let trace = try await RuleEngine(requestExecutor: TVRuleExecutor(stage: "search")).search(RuleExecutionConfig(plugin: plugin), keyword: keyword)
                            return TVSourceResult(plugin: plugin, matches: trace.response.data, status: "请选择匹配条目")
                        } catch RuleError.captchaRequired {
                            return TVSourceResult(plugin: plugin, status: "暂不支持：此来源要求验证码 / 浏览器验证")
                        } catch RuleError.noResult {
                            return TVSourceResult(plugin: plugin, status: "没有匹配结果；可尝试原名或简称")
                        } catch {
                            return TVSourceResult(plugin: plugin, status: TVRuleFailure.describe(error))
                        }
                    }
                }
                for await result in group {
                    guard !Task.isCancelled else { group.cancelAll(); return }
                    if let index = results.firstIndex(where: { $0.id == result.id }) { results[index] = result }
                }
            }
        }
    }
}

enum TVMediaError: LocalizedError {
    case invalidURL, mediaMissing, noEpisodes, javaScriptRequired(String), loginRequired, captchaRequired, http(Int)
    var errorDescription: String? {
        switch self {
        case .invalidURL: "媒体地址无效：只接受 HTTP / HTTPS。"
        case .mediaMissing: "媒体 URL 无法取得：页面没有可识别的静态媒体。尚不能断定需要 JavaScript。"
        case .noEpisodes: "章节解析失败：来源没有返回有效集数。"
        case .javaScriptRequired(let host): "需要 JavaScript：\(host) 返回编码的播放器配置与外部脚本，没有静态媒体 URL。当前不执行网页脚本，请选择其他线路或来源。"
        case .loginRequired: "需要登录：播放页返回 HTTP 401。"
        case .captchaRequired: "需要 CAPTCHA / 浏览器验证：播放页返回验证挑战。"
        case .http(let status): "网络请求失败：播放页返回 HTTP \(status)。"
        }
    }
}

struct TVStaticMediaResolver: Sendable {
    func resolve(plugin: Plugin, raw: String, title: String, episode: String) async throws -> TVPlaybackRequest {
        guard let page = webURL(EpisodeURL.normalize(baseUrl: plugin.baseUrl, raw: raw)) else { throw TVMediaError.invalidURL }
        var headers = plugin.buildHttpHeaders()
        if let ua = PluginCookieStore.shared.userAgent(for: plugin.name), !ua.isEmpty { headers["user-agent"] = ua }
        var media = directMedia(page)
        var parent = page
        do {
            if media == nil {
                let first = try await inspect(page, parent: nil, plugin: plugin, headers: headers)
                media = first.media; parent = first.url
                if media == nil, let frame = first.frame, frame != page {
                    let second = try await inspect(frame, parent: first.url, plugin: plugin, headers: headers)
                    media = second.media; parent = second.url
                }
            }
            guard let media else { throw TVMediaError.mediaMissing }
            if headers["referer"] == nil { headers["referer"] = parent.absoluteString }
            let cookie = PluginCookieStore.shared.cookieHeader(pluginName: plugin.name, url: media.absoluteString)
            if !cookie.isEmpty { headers["cookie"] = cookie }
            TVTrace.log(plugin.name, "resolved", "mediaExists=true url=\(TVTrace.safeURL(media.absoluteString))")
            return TVPlaybackRequest(url: media, httpHeaders: headers, title: title, episodeName: episode)
        } catch {
            TVTrace.log(plugin.name, "resolve-failed", "mediaExists=false reason=\(error.localizedDescription)")
            throw error
        }
    }
    private func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }
    private func directMedia(_ url: URL) -> URL? {
        let decoded = webURL(MediaUtility.decodeVideoSource(url.absoluteString)) ?? url
        return ["m3u8", "mp4", "m4v", "mov", "mkv", "webm", "ts"].contains(decoded.pathExtension.lowercased()) ? decoded : nil
    }
    private func inspect(_ page: URL, parent: URL?, plugin: Plugin, headers: [String: String]) async throws -> (media: URL?, frame: URL?, url: URL) {
        try Task.checkCancellation()
        var fields = headers
        if fields["referer"] == nil { fields["referer"] = parent?.absoluteString ?? plugin.baseUrl }
        let response = try await TVMediaPageClient().get(page, plugin: plugin, headers: fields)
        try Task.checkCancellation()
        let parsed = try HTMLDocument(string: response.text)
        var frame: URL?
        for node in parsed.xpath("//video[@src] | //video/source[@src] | //iframe[@src]") {
            guard let raw = node.attr("src"), let url = webURL(EpisodeURL.normalize(baseUrl: response.url.absoluteString, raw: raw)) else { continue }
            if let media = directMedia(url) { return (media, nil, response.url) }
            if node.tag == "iframe", frame == nil { frame = url }
        }
        // MacCMS publishes a JSON literal, not executable JS. Decode its declared encoding only.
        for script in parsed.xpath("//script[not(@src)]") {
            if let media = staticPlayerJSON(script.stringValue) { return (media, nil, response.url) }
        }
        if frame == nil, response.text.contains("PlayConfig"), response.text.contains("Vurl"),
           !parsed.xpath("//script[@src]").isEmpty {
            throw TVMediaError.javaScriptRequired(response.url.host ?? "播放器页")
        }
        TVTrace.log(plugin.name, "static-parse", "mediaExists=false iframeExists=\(frame != nil)")
        return (nil, frame, response.url)
    }
    private func staticPlayerJSON(_ script: String) -> URL? {
        guard let marker = script.range(of: #"(?:var|let|const)\s+player_[A-Za-z0-9_]+\s*=\s*\{"#, options: .regularExpression) else { return nil }
        let start = script.index(before: marker.upperBound)
        var depth = 0, quoted = false, escaped = false
        for i in script[start...].indices {
            let c = script[i]
            if quoted {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { quoted = false }
            } else if c == "\"" { quoted = true }
            else if c == "{" { depth += 1 }
            else if c == "}" {
                depth -= 1
                if depth == 0 {
                    guard let data = String(script[start...i]).data(using: .utf8),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          var value = json["url"] as? String else { return nil }
                    let encoding = (json["encrypt"] as? NSNumber)?.intValue ?? Int(json["encrypt"] as? String ?? "0") ?? 0
                    if encoding == 2 {
                        guard let raw = Data(base64Encoded: value), let decoded = String(data: raw, encoding: .utf8) else { return nil }
                        value = decoded
                    }
                    if encoding == 1 || encoding == 2 { value = value.removingPercentEncoding ?? value }
                    guard let url = webURL(value) else { return nil }
                    return directMedia(url)
                }
            }
        }
        return nil
    }
}
