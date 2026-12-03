import Foundation
import Fuzi

/// Compile a small, bounded data-expression grammar. Never eval arbitrary page source.
/// Unsupported expressions (including functions, loops, property constructors and template JS) fail closed.
struct TVJavaScriptMediaExtractor: Sendable {
    func extract(html: String, page: URL, userAgent: String, network: TVJavaScriptNetworkBridge) async throws -> URL? {
        guard html.utf8.count <= 2 * 1024 * 1024 else { throw TVJavaScriptError.limit("HTML") }
        let document = try HTMLDocument(string: html)
        var expressions: [[String: Any]] = []
        for script in document.xpath("//script[not(@src)]").prefix(32) {
            let text = script.stringValue
            guard text.utf8.count <= 128 * 1024 else { continue }
            var declarations: [String: String] = [:]
            for match in Self.matches(#"\b(?:var|let|const)\s+([A-Za-z_$][\w$]*)\s*=\s*([^;\n]{1,8192})"#, text) {
                guard let start = Range(match.range, in: text)?.lowerBound, TVMediaDocument.isCode(text, at: start),
                      let name = Range(match.range(at: 1), in: text), let body = Range(match.range(at: 2), in: text) else { continue }
                declarations[String(text[name])] = String(text[body])
            }
            for match in Self.matches(#"(?:\b(?:url|src)\s*:|\bvideo\.src\s*=)\s*([^;\n]{1,8192})"#, text) {
                guard expressions.count < 32, let start = Range(match.range, in: text)?.lowerBound,
                      TVMediaDocument.isCode(text, at: start), let body = Range(match.range(at: 1), in: text) else { continue }
                var parser = ExpressionParser(String(text[body]), declarations: declarations)
                if let expression = try? parser.parse() { expressions.append(expression) }
            }
        }
        guard !expressions.isEmpty else { return nil }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: expressions), as: UTF8.self)
        // Only our interpreter executes. The page contributes JSON AST/data, never JS code.
        let adapter = "const input=" + json + ";\n" + Self.interpreter
        let value = try await TVJavaScriptRuntime().evaluate(adapter: adapter, environment: TVBrowserEnvironment(url: page, userAgent: userAgent), network: network)
        guard let candidates = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String] else { return nil }
        for value in candidates {
            if let url = TVMediaDocument.webURL(value, relativeTo: page), let media = TVMediaDocument.directMedia(url) { return media }
        }
        return nil
    }

    private static func matches(_ pattern: String, _ text: String) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return Array(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(32))
    }

    private static let interpreter = #"""
    const compute=(node,depth=0)=>{
      if(depth>12)throw new Error('expression depth');
      let result;
      switch(node.kind){
        case 'literal':result=node.value;break;
        case 'concat':result=String(compute(node.left,depth+1))+String(compute(node.right,depth+1));break;
        case 'member':{const value=compute(node.object,depth+1);result=value!==null&&Object.prototype.hasOwnProperty.call(value,node.key)?value[node.key]:undefined;break}
        case 'call':{
          const args=node.args.map(value=>compute(value,depth+1));
          switch(node.name){
            case 'atob':result=atob(args[0]);break;case 'btoa':result=btoa(args[0]);break;
            case 'decodeURIComponent':result=decodeURIComponent(args[0]);break;case 'encodeURIComponent':result=encodeURIComponent(args[0]);break;
            case 'JSON.parse':result=JSON.parse(args[0]);break;case 'JSON.stringify':result=JSON.stringify(args[0]);break;
            default:throw new Error('unsupported expression');
          }break;
        }
        default:throw new Error('unsupported expression');
      }
      if(typeof result==='string'&&result.length>65536)throw new Error('expression size');
      return result;
    };
    const values=[];for(const expression of input){try{const value=compute(expression);if(typeof value==='string')values.push(value)}catch{}}
    return values;
    """#
}

private struct ExpressionParser {
    let source: [Character]
    let declarations: [String: String]
    var index = 0
    var visited: Set<String> = []
    var depth = 0
    var nodes = 0
    private var budget = ExpressionBudget()
    init(_ source: String, declarations: [String: String]) { self.source = Array(source); self.declarations = declarations }

    mutating func parse() throws -> [String: Any] {
        let value = try expression()
        space()
        guard index == source.count || [",", "}", ")"].contains(source[index]) else { throw TVJavaScriptError.invalidResult }
        return value
    }
    private mutating func space() { while index < source.count, source[index].isWhitespace { index += 1 } }
    private mutating func take(_ c: Character) -> Bool { space(); if index < source.count, source[index] == c { index += 1; return true }; return false }
    private mutating func expression() throws -> [String: Any] {
        var value = try atom()
        while take("+") { value = ["kind": "concat", "left": value, "right": try atom()] }
        return value
    }
    private mutating func atom() throws -> [String: Any] {
        nodes += 1; depth += 1; defer { depth -= 1 }
        budget.nodes += 1
        guard budget.nodes < 128, nodes < 128, depth < 10 else { throw TVJavaScriptError.limit("expression") }
        space(); guard index < source.count else { throw TVJavaScriptError.invalidResult }
        var value: [String: Any]
        if source[index] == "\"" || source[index] == "'" {
            let quote = source[index]; index += 1
            var literal = ""; var closed = false
            while index < source.count {
                let c = source[index]; index += 1
                if c == quote { closed = true; break }
                if c == "\\" {
                    guard index < source.count else { throw TVJavaScriptError.invalidResult }
                    let escape = source[index]; index += 1
                    switch escape {
                    case "n": literal += "\n"
                    case "r": literal += "\r"
                    case "t": literal += "\t"
                    case "\\", "\"", "'", "/": literal.append(escape)
                    default: throw TVJavaScriptError.blocked("JS escape")
                    }
                } else { literal.append(c) }
            }
            guard closed else { throw TVJavaScriptError.invalidResult }
            value = ["kind": "literal", "value": literal]
        } else if take("(") {
            value = try expression(); guard take(")") else { throw TVJavaScriptError.invalidResult }
        } else {
            let start = index
            while index < source.count, source[index].isASCII, source[index].isLetter || source[index].isNumber || source[index] == "_" || source[index] == "$" || source[index] == "." { index += 1 }
            guard index > start else { throw TVJavaScriptError.invalidResult }
            let name = String(source[start..<index])
            if take("(") {
                guard ["atob", "btoa", "decodeURIComponent", "encodeURIComponent", "JSON.parse", "JSON.stringify"].contains(name) else { throw TVJavaScriptError.blocked("JS function") }
                let arg = try expression()
                guard take(")") else { throw TVJavaScriptError.invalidResult }
                value = ["kind": "call", "name": name, "args": [arg]]
            } else {
                guard !visited.contains(name), visited.count < 8, let definition = declarations[name] else { throw TVJavaScriptError.invalidResult }
                var nested = ExpressionParser(definition, declarations: declarations)
                nested.budget = budget
                nested.visited = visited.union([name]); value = try nested.parse()
            }
        }
        if take(".") {
            let start = index
            while index < source.count, source[index].isASCII, source[index].isLetter || source[index] == "_" { index += 1 }
            let key = String(source[start..<index])
            guard ["url", "src", "file", "playUrl"].contains(key) else { throw TVJavaScriptError.blocked("JS property") }
            value = ["kind": "member", "key": key, "object": value]
        }
        return value
    }
}

private final class ExpressionBudget { var nodes = 0 }
