import Foundation
import os

enum TVJavaScriptError: Error, LocalizedError, Sendable {
    case blocked(String), limit(String), exception, timeout, invalidResult
    case rateLimited, permissionDenied(String), providerFailure(String, String, Int)
    var errorDescription: String? {
        switch self {
        case .blocked(let feature): "来源运行能力未支持：\(feature)"
        case .limit(let limit): "来源解析超过限制：\(limit)"
        case .exception: "来源 JavaScript 执行失败（异常内容不记录，避免泄露凭证）"
        case .timeout: "来源 JavaScript 解析超时"
        case .invalidResult: "JavaScript 未返回可验证的 HTTP 媒体地址"
        case .rateLimited: "来源请求受到限流，请稍后重试。"
        case .permissionDenied(let provider): "来源未授予播放权限：\(provider)。未取得媒体地址。"
        case .providerFailure(let provider, let stage, let code): "\(provider) 解析失败：\(stage)，code=\(code)"
        }
    }
}

struct TVJavaScriptNetworkResponse: Sendable {
    let data: Data
    let url: URL
    let status: Int
    let headers: [String: String]
    var text: String { String(decoding: data, as: UTF8.self) }
}

/// Exact-origin capability list. The script cannot expand its own network authority.
struct TVJavaScriptNetworkPolicy: Sendable {
    var origins: Set<String>
    var maximumRequests = 16
    var maximumResponseBytes = 2 * 1024 * 1024
    var maximumTotalBytes = 8 * 1024 * 1024
    var maximumRedirects = 5
    var timeout: TimeInterval = 12

    static func origin(_ url: URL) -> String {
        "\(url.scheme?.lowercased() ?? "")://\(url.host?.lowercased() ?? ""):\(url.port ?? (url.scheme == "https" ? 443 : 80))"
    }
    func permits(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host != nil &&
        url.user == nil && url.password == nil && origins.contains(Self.origin(url))
    }
}

/// Native URLSession, not a browser stack: no CORS/preflight, cache API, service worker or TLS bypass.
final class TVJavaScriptNetworkBridge: @unchecked Sendable {
    let cookies: TVCookieJar
    let policy: TVJavaScriptNetworkPolicy
    private let configuration: URLSessionConfiguration
    private let counts = OSAllocatedUnfairLock(initialState: (requests: 0, bytes: 0))

    init(policy: TVJavaScriptNetworkPolicy, cookies: TVCookieJar = TVCookieJar(),
         configuration: URLSessionConfiguration = .ephemeral) {
        self.policy = policy; self.cookies = cookies
        self.configuration = configuration.copy() as! URLSessionConfiguration
        self.configuration.httpCookieStorage = cookies.storage
        self.configuration.httpShouldSetCookies = false // Explicitly scoped on every redirect.
        self.configuration.timeoutIntervalForRequest = policy.timeout
        self.configuration.timeoutIntervalForResource = policy.timeout
        KazumiNetworkPolicy.applyProxy(to: self.configuration)
    }

    func request(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil,
                 credentials: Bool = true) async throws -> TVJavaScriptNetworkResponse {
        try Task.checkCancellation()
        guard policy.permits(url) else { throw TVJavaScriptError.blocked("network origin / scheme") }
        guard ["GET", "POST", "HEAD"].contains(method.uppercased()) else { throw TVJavaScriptError.blocked("HTTP method") }
        guard (body?.count ?? 0) <= policy.maximumResponseBytes else { throw TVJavaScriptError.limit("request body") }
        try reserveRequest()
        var request = URLRequest(url: url); request.httpMethod = method.uppercased(); request.httpBody = body
        for (name, value) in headers where !["cookie", "host", "content-length", "connection"].contains(name.lowercased()) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if credentials { let cookie = cookies.header(for: url); if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") } }
        let delegate = Redirects(bridge: self, credentials: credentials)
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw TVJavaScriptError.invalidResult }
        if credentials { cookies.capture(http) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < policy.maximumResponseBytes else { throw TVJavaScriptError.limit("response bytes") }
            data.append(byte)
            // Batch accounting, then account the remainder below.
            if data.count % 4096 == 0 { try account(4096) }
        }
        try account(data.count % 4096)
        let fields = http.allHeaderFields.reduce(into: [String: String]()) {
            let key = String(describing: $1.key).lowercased()
            if !["set-cookie", "set-cookie2"].contains(key) { $0[key] = String(describing: $1.value) }
        }
        TVTrace.log("JS", "http", "status=\(http.statusCode) bytes=\(data.count) host=\(url.host ?? "unknown")")
        return TVJavaScriptNetworkResponse(data: data, url: http.url ?? url, status: http.statusCode, headers: fields)
    }

    private func reserveRequest() throws {
        try counts.withLock { value in
            guard value.requests < policy.maximumRequests else { throw TVJavaScriptError.limit("request count") }
            value.requests += 1
        }
    }

    private func account(_ bytes: Int) throws {
        try counts.withLock { value in
            value.bytes += bytes
            guard value.bytes <= policy.maximumTotalBytes else { throw TVJavaScriptError.limit("total response bytes") }
        }
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let bridge: TVJavaScriptNetworkBridge
        let credentials: Bool
        var count = 0
        init(bridge: TVJavaScriptNetworkBridge, credentials: Bool) { self.bridge = bridge; self.credentials = credentials }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            count += 1
            guard count <= bridge.policy.maximumRedirects, let url = request.url, bridge.policy.permits(url) else {
                task.cancel(); completionHandler(nil); return
            }
            do { try bridge.reserveRequest() } catch { task.cancel(); completionHandler(nil); return }
            if credentials { bridge.cookies.capture(response) }
            var next = request
            if response.url.map(TVJavaScriptNetworkPolicy.origin) != TVJavaScriptNetworkPolicy.origin(url) {
                for name in Array(next.allHTTPHeaderFields?.keys ?? Dictionary<String, String>().keys)
                where !["accept", "accept-language", "content-type", "user-agent"].contains(name.lowercased()) {
                    next.setValue(nil, forHTTPHeaderField: name)
                }
                // Do not replay a sensitive POST payload onto a different origin (307/308).
                if next.httpBody != nil || next.httpBodyStream != nil || next.httpMethod == "POST" { task.cancel(); completionHandler(nil); return }
            }
            next.setValue(nil, forHTTPHeaderField: "Cookie")
            if credentials { let cookie = bridge.cookies.header(for: url); if !cookie.isEmpty { next.setValue(cookie, forHTTPHeaderField: "Cookie") } }
            completionHandler(next)
        }
    }
}
