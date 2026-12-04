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
    var redirected = false
    var text: String { String(decoding: data, as: UTF8.self) }
}

/// The initiating document stays fixed across redirects. This is a bounded HTTP subset, not CORS/WebKit.
struct TVJavaScriptHTTPContext: Sendable {
    enum Credentials: String, Sendable { case include, omit; case sameOrigin = "same-origin" }
    enum Redirect: String, Sendable { case follow, error, manual }
    enum ReferrerPolicy: String, Sendable {
        case noReferrer = "no-referrer", sameOrigin = "same-origin", origin
        case noReferrerWhenDowngrade = "no-referrer-when-downgrade"
        case strictOrigin = "strict-origin", originWhenCrossOrigin = "origin-when-cross-origin"
        case strictOriginWhenCrossOrigin = "strict-origin-when-cross-origin", unsafeURL = "unsafe-url"
    }
    let pageURL: URL
    var credentials: Credentials = .sameOrigin
    var redirect: Redirect = .follow
    var referrer: URL?
    var referrerPolicy: ReferrerPolicy = .strictOriginWhenCrossOrigin
    var credentialsOriginTainted = false

    func permitsCookies(_ url: URL) -> Bool {
        credentials == .include || (credentials == .sameOrigin && !credentialsOriginTainted && TVJavaScriptNetworkPolicy.origin(url) == TVJavaScriptNetworkPolicy.origin(pageURL))
    }

    func referer(to url: URL) -> String? {
        guard let referrer, var parts = URLComponents(url: referrer, resolvingAgainstBaseURL: true) else { return nil }
        let same = TVJavaScriptNetworkPolicy.origin(referrer) == TVJavaScriptNetworkPolicy.origin(url)
        let downgrade = referrer.scheme?.lowercased() == "https" && url.scheme?.lowercased() == "http"
        switch referrerPolicy {
        case .noReferrer: return nil
        case .sameOrigin: if !same { return nil }
        case .noReferrerWhenDowngrade, .strictOrigin, .strictOriginWhenCrossOrigin:
            if downgrade { return nil }
        default: break
        }
        parts.user = nil; parts.password = nil; parts.fragment = nil
        if referrerPolicy == .origin || referrerPolicy == .strictOrigin ||
            (!same && (referrerPolicy == .originWhenCrossOrigin || referrerPolicy == .strictOriginWhenCrossOrigin)) {
            parts.path = "/"; parts.query = nil
        }
        return parts.url?.absoluteString
    }
}

/// Exact-origin capability list. The script cannot expand its own network authority.
struct TVJavaScriptNetworkPolicy: Sendable {
    var origins: Set<String>
    var maximumRequests = 16
    var maximumResponseBytes = 2 * 1024 * 1024
    var maximumTotalBytes = 8 * 1024 * 1024
    var maximumRedirects = 5
    var timeout: TimeInterval = 12
    /// AGE's reviewed client uses jQuery same-origin Ajax. Never apply this to arbitrary fetch/XHR.
    var addSameOriginXHRHeader = false
    var documentReferrerPolicy: TVJavaScriptHTTPContext.ReferrerPolicy?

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
        self.configuration.httpCookieStorage = nil
        self.configuration.httpShouldSetCookies = false // Explicitly scoped on every redirect.
        self.configuration.urlCredentialStorage = nil
        self.configuration.timeoutIntervalForRequest = policy.timeout
        self.configuration.timeoutIntervalForResource = policy.timeout
        KazumiNetworkPolicy.applyProxy(to: self.configuration)
    }

    func request(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil,
                 context originalContext: TVJavaScriptHTTPContext? = nil) async throws -> TVJavaScriptNetworkResponse {
        try Task.checkCancellation()
        guard policy.permits(url) else { throw TVJavaScriptError.blocked("network origin / scheme") }
        guard ["GET", "POST", "HEAD"].contains(method.uppercased()) else { throw TVJavaScriptError.blocked("HTTP method") }
        guard (body?.count ?? 0) <= policy.maximumResponseBytes else { throw TVJavaScriptError.limit("request body") }
        var context = originalContext
        if let current = context, TVJavaScriptNetworkPolicy.origin(url) != TVJavaScriptNetworkPolicy.origin(current.pageURL) {
            context?.credentialsOriginTainted = true
        }
        if var current = context {
            // Main fetch stores the computed referrer before the first hop, not just on redirects.
            current.referrer = current.referer(to: url).flatMap(URL.init(string:))
            context = current
        }
        if context?.redirect == .manual { throw TVJavaScriptError.blocked("manual redirect / opaque response") }
        try reserveRequest()
        var request = URLRequest(url: url); request.httpMethod = method.uppercased(); request.httpBody = body
        request.httpShouldHandleCookies = false
        for (name, value) in headers where !["cookie", "host", "content-length", "connection"].contains(name.lowercased()) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let context {
            request.setValue(context.referer(to: url), forHTTPHeaderField: "Referer")
            if policy.addSameOriginXHRHeader, TVJavaScriptNetworkPolicy.origin(url) == TVJavaScriptNetworkPolicy.origin(context.pageURL),
               request.value(forHTTPHeaderField: "X-Requested-With") == nil {
                request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            }
        }
        if context?.permitsCookies(url) ?? true { let cookie = cookies.header(for: url); if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") } }
        let delegate = Redirects(bridge: self, context: context, request: request)
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw TVJavaScriptError.invalidResult }
        if delegate.context?.permitsCookies(http.url ?? url) ?? true { cookies.capture(http) }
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
        return TVJavaScriptNetworkResponse(data: data, url: http.url ?? url, status: http.statusCode, headers: fields, redirected: delegate.count > 0)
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
        var context: TVJavaScriptHTTPContext?
        var currentRequest: URLRequest
        var count = 0
        init(bridge: TVJavaScriptNetworkBridge, context: TVJavaScriptHTTPContext?, request: URLRequest) {
            self.bridge = bridge; self.context = context; self.currentRequest = request
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            count += 1
            guard context?.redirect != .error, count <= bridge.policy.maximumRedirects, let url = request.url, bridge.policy.permits(url) else {
                task.cancel(); completionHandler(nil); return
            }
            do { try bridge.reserveRequest() } catch { task.cancel(); completionHandler(nil); return }
            if context?.permitsCookies(response.url ?? currentRequest.url!) ?? true { bridge.cookies.capture(response) }
            // Do not depend on a URLProtocol/server-specific proposed method/body rewrite.
            var next = currentRequest; next.url = url
            let method = currentRequest.httpMethod?.uppercased() ?? "GET"
            if ((response.statusCode == 301 || response.statusCode == 302) && method == "POST") ||
                (response.statusCode == 303 && !["GET", "HEAD"].contains(method)) {
                next.httpMethod = "GET"; next.httpBody = nil; next.httpBodyStream = nil
                for name in ["Content-Type", "Content-Length", "Content-Encoding", "Content-Language", "Content-Location"] { next.setValue(nil, forHTTPHeaderField: name) }
            }
            if response.url.map(TVJavaScriptNetworkPolicy.origin) != TVJavaScriptNetworkPolicy.origin(url) {
                context?.credentialsOriginTainted = true
                for name in Array(next.allHTTPHeaderFields?.keys ?? Dictionary<String, String>().keys)
                where !["accept", "accept-language", "content-type", "user-agent"].contains(name.lowercased()) {
                    next.setValue(nil, forHTTPHeaderField: name)
                }
                // Do not replay a sensitive POST payload onto a different origin (307/308).
                if next.httpBody != nil || next.httpBodyStream != nil || next.httpMethod == "POST" { task.cancel(); completionHandler(nil); return }
            }
            if let field = response.value(forHTTPHeaderField: "Referrer-Policy") {
                for token in field.split(separator: ",") {
                    if let policy = TVJavaScriptHTTPContext.ReferrerPolicy(rawValue: token.trimmingCharacters(in: .whitespaces)) { context?.referrerPolicy = policy }
                }
            }
            if var context {
                let referrer = context.referer(to: url)
                next.setValue(referrer, forHTTPHeaderField: "Referer")
                context.referrer = referrer.flatMap(URL.init(string:)); self.context = context
            }
            next.setValue(nil, forHTTPHeaderField: "Cookie")
            if context?.permitsCookies(url) ?? true { let cookie = bridge.cookies.header(for: url); if !cookie.isEmpty { next.setValue(cookie, forHTTPHeaderField: "Cookie") } }
            currentRequest = next
            completionHandler(next)
        }
    }
}
