import Foundation
import CryptoKit
import Fuzi

/// Native, developer-reviewed manifest. Page JS cannot authorize itself.
struct TVPageScriptPolicy: Sendable {
    var inlineSHA256: Set<String> = []
    var externalSHA256: [String: String] = [:]
    var pageOrigins: Set<String> = []
    var networkOrigins: Set<String> = []
    var timeout: TimeInterval = 15
    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
}

struct TVPageScriptLoader: Sendable {
    enum Script: Sendable { case inline(String), external(URL) }
    let scripts: [Script]
    init(environment: TVBrowserEnvironment, policy: TVPageScriptPolicy) throws {
        guard policy.pageOrigins.contains(TVJavaScriptNetworkPolicy.origin(environment.url)) else { throw TVJavaScriptError.blocked("unreviewed page origin") }
        let document = try HTMLDocument(string: environment.html)
        let nodes = document.xpath("//script")
        guard nodes.count <= 8 else { throw TVJavaScriptError.limit("page script count") }
        let base = document.firstChild(xpath: "//base[@href]")?.attr("href").flatMap { TVMediaDocument.webURL($0, relativeTo: environment.url) } ?? environment.url
        var plan: [Script] = []
        for node in nodes {
            let type = (node.attr("type") ?? "").lowercased()
            if ["application/json", "application/ld+json"].contains(type) { continue }
            guard ["", "text/javascript", "application/javascript"].contains(type), node.attr("async") == nil,
                  node.attr("defer") == nil, node.attr("nomodule") == nil else { throw TVJavaScriptError.blocked("module / async / defer page scripts") }
            if let raw = node.attr("src"), !raw.isEmpty {
                guard let url = TVMediaDocument.webURL(raw, relativeTo: base), policy.externalSHA256[url.absoluteString] != nil else {
                    throw TVJavaScriptError.blocked("unreviewed external page script")
                }
                plan.append(.external(url))
            } else {
                let code = node.stringValue
                if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                guard code.utf8.count <= 128 * 1024, policy.inlineSHA256.contains(TVPageScriptPolicy.hash(code)) else {
                    throw TVJavaScriptError.blocked("unreviewed inline page script")
                }
                plan.append(.inline(code))
            }
        }
        scripts = plan
    }

    var adapter: String {
        var lines: [String] = []
        for (index, script) in scripts.enumerated() {
            switch script {
            case .inline: lines.append("__tv_inline(\(index));")
            case .external(let url):
                let literal = String(decoding: try! JSONSerialization.data(withJSONObject: url.absoluteString, options: .fragmentsAllowed), as: UTF8.self)
                lines.append("await __tv_loadReviewedScript(\(literal));")
            }
        }
        lines.append("__tv_documentReady(); await new Promise(()=>{});")
        return lines.joined(separator: "\n")
    }
}
