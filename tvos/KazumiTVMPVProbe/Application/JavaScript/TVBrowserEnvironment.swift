import Foundation
import Fuzi

struct TVBrowserEnvironment: Sendable {
    let url: URL
    var html = ""
    var userAgent = "KazumiTV"
    var headers: [String: String] = [:]
    /// Only developer-reviewed, SHA-256 pinned scripts may be evaluated. Page JS cannot add pins.
    var scriptSHA256: [String: String] = [:]
    var timeout: TimeInterval = 20
    var manualDocumentLifecycle = false

    func snapshot() throws -> String {
        guard html.utf8.count <= 2 * 1024 * 1024 else { throw TVJavaScriptError.limit("HTML") }
        var count = 0
        func node(_ element: XMLElement, depth: Int) -> [String: Any] {
            count += 1
            var children: [[String: Any]] = []
            if depth < 16 {
                for child in element.children {
                    guard count < 512 else { break }
                    children.append(node(child, depth: depth + 1))
                }
            }
            return ["tag": element.tag ?? "div", "attrs": element.attributes, "text": String(element.stringValue.prefix(8192)), "children": children]
        }
        let root = try HTMLDocument(string: html.isEmpty ? "<html><head></head><body></body></html>" : html)
        let dom = root.root.map { node($0, depth: 0) } ?? [:]
        let value: [String: Any] = ["url": url.absoluteString, "userAgent": userAgent, "dom": dom,
                                  "manualDocumentLifecycle": manualDocumentLifecycle]
        return String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }
}
