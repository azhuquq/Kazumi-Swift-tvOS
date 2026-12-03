import Foundation
import CoreFoundation

/// Structured diagnostics never include headers, response bodies or URL query values.
enum TVTrace {
    static func safeURL(_ value: String) -> String {
        guard var parts = URLComponents(string: value), parts.host != nil else { return "[invalid URL]" }
        parts.user = nil; parts.password = nil; parts.fragment = nil
        parts.queryItems = parts.queryItems?.map { URLQueryItem(name: $0.name, value: "REDACTED") }
        parts.path = parts.path.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.count > 48 ? "REDACTED" : String($0) }.joined(separator: "/")
        return parts.string ?? "[URL]"
    }
    static func redact(_ text: String) -> String {
        if text.range(of: #"(?i)(cookie|authorization|ticket|token|password)\s*[:=]"#, options: .regularExpression) != nil {
            return "[sensitive diagnostic redacted]"
        }
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s<>"']+"#) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            if let range = Range(match.range, in: result) { result.replaceSubrange(range, with: safeURL(String(result[range]))) }
        }
        return String(result.prefix(700))
    }
    static func log(_ plugin: String, _ stage: String, _ message: String) {
        FileHandle.standardOutput.write(Data("TV_RULE name=\(plugin) stage=\(stage) \(redact(message))\n".utf8))
    }
}

struct TVRuleExecutor: RuleRequestExecutor {
    let stage: String
    func execute(_ request: PreparedRuleRequest, config: RuleExecutionConfig) async throws -> String {
        TVTrace.log(config.pluginName, stage, "request=\(TVTrace.safeURL(request.url)) method=\(request.method)")
        do {
            let raw = try await RuleHTTPClient.shared.execute(request, config: config)
            // The shared client exposes text only. Do not fabricate exact status or MIME.
            TVTrace.log(config.pluginName, stage, "statusClass=2xx contentType=not-exposed-by-shared-client bytes=\(raw.utf8.count)")
            return raw
        } catch {
            TVTrace.log(config.pluginName, stage, "failure=\(TVRuleFailure.describe(error))")
            throw error
        }
    }
}

enum TVRuleFailure {
    static func describe(_ error: Error) -> String {
        if let rule = error as? RuleError {
            switch rule {
            case .captchaRequired: return "需要 CAPTCHA / 浏览器验证"
            case .noResult: return "没有匹配结果，可修改搜索名称"
            case .searchFailed(_, let cause): return "来源搜索失败：" + (cause.map(TVTrace.redact) ?? "规则或网络异常")
            case .chapterFailed(_, let cause): return "章节解析失败：" + (cause.map(TVTrace.redact) ?? "没有有效线路，请检查规则")
            }
        }
        return TVTrace.redact(error.localizedDescription)
    }
}

actor TVChapterService {
    static let shared = TVChapterService()
    private var cache: [String: [Road]] = [:]
    private var pending: [String: Task<[Road], Error>] = [:]
    func chapters(plugin: Plugin, source: String) async throws -> [Road] {
        let key = plugin.toJSON().serialized(pretty: false) + source
        if let value = cache[key] { return value }
        if let task = pending[key] { return try await task.value }
        let task = Task {
            let trace = try await RuleEngine(requestExecutor: TVRuleExecutor(stage: "chapters")).queryChapters(RuleExecutionConfig(plugin: plugin), source: source)
            TVTrace.log(plugin.name, "chapters", "roads=\(trace.roads.count) episodes=\(trace.roads.map { $0.data.count }.reduce(0,+))")
            return trace.roads
        }
        pending[key] = task
        defer { pending[key] = nil }
        let result = try await task.value
        cache[key] = result
        return result
    }
}
