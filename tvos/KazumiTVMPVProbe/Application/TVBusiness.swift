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
