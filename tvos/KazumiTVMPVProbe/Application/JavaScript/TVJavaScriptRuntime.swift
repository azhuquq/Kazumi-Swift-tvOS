import Foundation
import JavaScriptCore
import CryptoKit
import os

struct TVJavaScriptRuntime: Sendable {
    /// App-authored adapter code. Untrusted values must be supplied as JSON data, never interpolated as code.
    func evaluate(adapter: String, environment: TVBrowserEnvironment, network: TVJavaScriptNetworkBridge,
                  observation: TVMediaObservationSession? = nil) async throws -> String {
        let context = TVJavaScriptContext(environment: environment, network: network, observation: observation?.frame(environment.url))
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await context.run(adapter: adapter)
        } onCancel: { context.cancel() }
    }

    func observePage(environment original: TVBrowserEnvironment, policy: TVPageScriptPolicy,
                     network: TVJavaScriptNetworkBridge, session: TVMediaObservationSession) async throws -> TVMediaCandidate {
        guard session.isActive else { throw CancellationError() }
        let plan = try TVPageScriptLoader(environment: original, policy: policy)
        var environment = original
        environment.scriptSHA256 = policy.externalSHA256
        environment.timeout = policy.timeout; environment.manualDocumentLifecycle = true
        let context = TVJavaScriptContext(environment: environment, network: network,
            observation: session.frame(environment.url), pagePlan: plan)
        _ = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await context.run(adapter: plan.adapter)
        } onCancel: { session.cancel(); context.cancel() }
        try Task.checkCancellation()
        guard session.isActive else { throw CancellationError() }
        guard let candidate = session.firstCandidate else { throw TVJavaScriptError.invalidResult }
        return candidate
    }

    func evaluateRemoteScript(_ source: String) throws -> Never {
        // Public tvOS JSC cannot enforce CPU/heap limits. Never advertise a timer as a sandbox.
        throw TVJavaScriptError.blocked("unreviewed remote JavaScript: no public hard CPU/heap limiter")
    }
}

/// JSValues and the VM never leave this serial queue. Each resolution gets a fresh VM and storage.
final class TVJavaScriptContext: @unchecked Sendable {
    private let queue = DispatchQueue(label: "kazumi.tv.javascript", qos: .userInitiated)
    private let environment: TVBrowserEnvironment
    private let network: TVJavaScriptNetworkBridge
    private let observation: TVMediaObservationFrame?
    private let pagePlan: TVPageScriptLoader?
    private var context: JSContext?
    private var tasks: [Int: Task<Void, Never>] = [:]
    private var scriptCount = 0
    private let result = ResultGate()

    init(environment: TVBrowserEnvironment, network: TVJavaScriptNetworkBridge,
         observation: TVMediaObservationFrame? = nil, pagePlan: TVPageScriptLoader? = nil) {
        self.environment = environment; self.network = network
        self.observation = observation; self.pagePlan = pagePlan
    }

    func run(adapter: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            guard result.install(continuation) else { return }
            queue.async { [self] in
                guard !result.finished else { return }
                do {
                    guard adapter.utf8.count <= 256 * 1024 else { throw TVJavaScriptError.limit("adapter size") }
                    let js = JSContext(virtualMachine: JSVirtualMachine())!
                    context = js
                    js.exceptionHandler = { [weak self] _, _ in self?.finish(.failure(TVJavaScriptError.exception)) }
                    let complete: @convention(block) (String, Bool) -> Void = { [weak self] value, success in
                        guard value.utf8.count <= 256 * 1024 else { self?.finish(.failure(TVJavaScriptError.limit("result bytes"))); return }
                        self?.finish(success ? .success(value) : .failure(TVJavaScriptError.exception))
                    }
                    let native: @convention(block) (String, String) -> String = { [weak self] op, input in
                        guard let self, !self.result.finished else { return "{\"error\":\"cancelled\"}" }
                        return self.native(op, input)
                    }
                    let request: @convention(block) (String) -> Void = { [weak self] input in self?.request(input) }
                    let observe: @convention(block) (String) -> Bool = { [weak self] payload in
                        guard let self, !self.result.finished, let frame = self.observation else { return false }
                        let accepted = frame.submit(payload)
                        if accepted, self.pagePlan != nil {
                            // Finish after the current JS stack/microtasks; do not throw into Response.text/load.
                            self.queue.async { [weak self] in self?.finish(.success("null")) }
                        }
                        return accepted
                    }
                    let inline: @convention(block) (Int) -> Void = { [weak self] index in
                        guard let self, !self.result.finished, self.observation?.session.isActive == true,
                              let plan = self.pagePlan, plan.scripts.indices.contains(index),
                              case .inline(let code) = plan.scripts[index] else { return }
                        self.context?.evaluateScript(code, withSourceURL: URL(string: "https://reviewed-inline.invalid/"))
                    }
                    let timer: @convention(block) (Int, Double) -> Void = { [weak self] id, delay in
                        guard let self, !self.result.finished else { return }
                        self.queue.asyncAfter(deadline: .now() + min(max(delay, 0), 20_000) / 1000) { [weak self] in
                            guard let self, !self.result.finished else { return }
                            self.context?.objectForKeyedSubscript("__tv_fireTimer")?.call(withArguments: [id])
                        }
                    }
                    js.setObject(complete, forKeyedSubscript: "__tv_complete" as NSString)
                    js.setObject(native, forKeyedSubscript: "__tv_native" as NSString)
                    js.setObject(request, forKeyedSubscript: "__tv_request" as NSString)
                    js.setObject(observe, forKeyedSubscript: "__tv_observe" as NSString)
                    js.setObject(inline, forKeyedSubscript: "__tv_inline" as NSString)
                    js.setObject(timer, forKeyedSubscript: "__tv_timer" as NSString)
                    js.evaluateScript("globalThis.__tv_environment=" + (try environment.snapshot()))
                    guard !result.finished else { return }
                    js.evaluateScript(TVBrowserBootstrap.source)
                    guard !result.finished else { return }
                    js.evaluateScript(TVCommonParserHooks.source)
                    guard !result.finished else { return }
                    if pagePlan != nil, observation?.session.firstCandidate != nil { finish(.success("null")); return }
                    js.evaluateScript("Promise.resolve((async function(){\n" + adapter + "\n})()).then(v=>__tv_complete(JSON.stringify(v)??'null',true),()=>__tv_complete('',false));")
                } catch { finish(.failure(error)) }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + environment.timeout) { [weak self] in
                self?.finish(.failure(TVJavaScriptError.timeout))
            }
        }
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ value: Result<String, Error>) {
        guard result.finish(value) else { return }
        queue.async { [self] in
            tasks.values.forEach { $0.cancel() }; tasks.removeAll()
            context?.exceptionHandler = nil
            // Remove native callbacks before releasing the context; no JSValue is retained by Swift tasks.
            for name in ["__tv_complete", "__tv_native", "__tv_request", "__tv_timer", "__tv_observe", "__tv_inline"] { context?.setObject(nil, forKeyedSubscript: name as NSString) }
            context = nil
        }
    }

    private func native(_ operation: String, _ input: String) -> String {
        do {
            guard input.utf8.count <= 3 * 1024 * 1024 else { throw TVJavaScriptError.limit("native input") }
            let args = (try JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] ?? [:]
            var value: Any = NSNull()
            switch operation {
            case "url":
                guard let raw = args["value"] as? String,
                      let url = URL(string: raw, relativeTo: (args["base"] as? String).flatMap(URL.init(string:)))?.absoluteURL,
                      url.host != nil, ["http", "https"].contains(url.scheme) else { throw TVJavaScriptError.invalidResult }
                let components = URLComponents(url: url, resolvingAgainstBaseURL: true)
                let defaultPort = url.scheme?.lowercased() == "https" ? 443 : 80
                let origin = "\(url.scheme ?? "")://\(url.host ?? "")" + (url.port.flatMap { $0 == defaultPort ? nil : ":\($0)" } ?? "")
                value = ["href": url.absoluteString, "origin": origin, "protocol": (url.scheme ?? "") + ":",
                         "hostname": url.host ?? "", "host": (url.host ?? "") + (url.port.map { ":\($0)" } ?? ""),
                         "port": url.port.map(String.init) ?? "", "pathname": components?.percentEncodedPath ?? "/", "search": components?.percentEncodedQuery.map { "?" + $0 } ?? "", "hash": components?.percentEncodedFragment.map { "#" + $0 } ?? ""]
            case "btoa":
                guard let text = args["text"] as? String, let bytes = text.data(using: .isoLatin1) else { throw TVJavaScriptError.invalidResult }
                value = bytes.base64EncodedString()
            case "atob":
                guard let text = args["text"] as? String else { throw TVJavaScriptError.invalidResult }
                let clean = text.filter { !$0.isWhitespace }
                guard let bytes = Data(base64Encoded: clean + String(repeating: "=", count: (4 - clean.count % 4) % 4)),
                      let text = String(data: bytes, encoding: .isoLatin1) else { throw TVJavaScriptError.invalidResult }
                value = text
            case "encode": value = Array((args["text"] as? String ?? "").utf8)
            case "decode":
                let bytes = (args["bytes"] as? [UInt8]) ?? []
                let encoding = (args["encoding"] as? String ?? "utf-8").lowercased()
                guard ["utf-8", "utf8", "iso-8859-1"].contains(encoding) else { throw TVJavaScriptError.blocked("TextDecoder encoding") }
                value = encoding == "iso-8859-1" ? String(data: Data(bytes), encoding: .isoLatin1) ?? "" : String(decoding: bytes, as: UTF8.self)
            case "console": value = true // Never log untrusted console contents (URL/signature/token).
            case "now": value = ProcessInfo.processInfo.systemUptime * 1000
            case "random":
                let count = args["count"] as? Int ?? 0
                guard (0...65536).contains(count) else { throw TVJavaScriptError.limit("random bytes") }
                value = (0..<count).map { _ in UInt8.random(in: .min ... .max) }
            case "unpackWasm": value = try TVJavaScriptDataCodec.unpackWasm(args["packed"] as? String ?? "").base64EncodedString()
            case "md5": value = Insecure.MD5.hash(data: Data((args["text"] as? String ?? "").utf8)).map { String(format: "%02x", $0) }.joined()
            case "aesCBC": value = try TVJavaScriptDataCodec.decrypt(hex: args["hex"] as? String ?? "", material: args["material"] as? String ?? "")
            case "stage":
                let name = args["name"] as? String ?? ""
                guard ["asset-loaded", "wasm-instantiated", "crypto-ready", "rpc-http", "protobuf-decoded", "media-decoded"].contains(name) else { throw TVJavaScriptError.invalidResult }
                TVTrace.log("AGE", "js-adapter", "stage=\(name)")
                value = true
            default: throw TVJavaScriptError.blocked("native operation")
            }
            return String(decoding: try JSONSerialization.data(withJSONObject: ["value": value]), as: UTF8.self)
        } catch { return "{\"error\":\"unsupported native operation or invalid data\"}" }
    }

    private func request(_ input: String) {
        if let observation, !observation.session.isActive { finish(.failure(CancellationError())); return }
        guard !result.finished, input.utf8.count <= 3 * 1024 * 1024,
              let args = try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any],
              let id = args["id"] as? Int else { finish(.failure(TVJavaScriptError.invalidResult)); return }
        if args["cancel"] as? Bool == true { tasks.removeValue(forKey: id)?.cancel(); return }
        guard tasks.count < 8, tasks[id] == nil, let raw = args["url"] as? String,
              let url = URL(string: raw, relativeTo: environment.url)?.absoluteURL else { reply(id, value: ["error": "request limit or invalid URL"]); return }
        let script = args["script"] as? Bool == true
        if script {
            guard scriptCount < 4, environment.scriptSHA256[url.absoluteString] != nil else {
                reply(id, value: ["error": "unreviewed script loading is disabled"]); return
            }
            scriptCount += 1
        }
        var headers = (args["headers"] as? [String: String]) ?? [:]
        let same = TVJavaScriptNetworkPolicy.origin(url) == TVJavaScriptNetworkPolicy.origin(environment.url)
        if !same { headers = headers.filter { ["accept", "accept-language", "content-type"].contains($0.key.lowercased()) } }
        for (key, value) in environment.headers where same || ["user-agent", "accept"].contains(key.lowercased()) { headers[key] = value }
        headers["User-Agent"] = environment.userAgent
        let fields = headers
        let method = args["method"] as? String ?? "GET"
        let body = (args["body"] as? String).flatMap { Data(base64Encoded: $0) }
        guard let credentials = TVJavaScriptHTTPContext.Credentials(rawValue: args["credentials"] as? String ?? "same-origin"),
              let redirect = TVJavaScriptHTTPContext.Redirect(rawValue: args["redirect"] as? String ?? "follow") else {
            reply(id, value: ["error": "invalid request context"]); return
        }
        let rawPolicy = args["referrerPolicy"] as? String ?? ""
        guard let referrerPolicy = rawPolicy.isEmpty ? (network.policy.documentReferrerPolicy ?? .strictOriginWhenCrossOrigin) :
            TVJavaScriptHTTPContext.ReferrerPolicy(rawValue: rawPolicy) else {
            reply(id, value: ["error": "invalid referrer policy"]); return
        }
        let rawReferrer = args["referrer"] as? String ?? "about:client"
        var referrer: URL? = rawReferrer.isEmpty ? nil : environment.url
        if !rawReferrer.isEmpty && rawReferrer != "about:client" {
            guard let url = URL(string: rawReferrer, relativeTo: environment.url)?.absoluteURL,
                  TVJavaScriptNetworkPolicy.origin(url) == TVJavaScriptNetworkPolicy.origin(environment.url) else {
                reply(id, value: ["error": "referrer must belong to the initiating origin"]); return
            }
            referrer = url
        }
        let httpContext = TVJavaScriptHTTPContext(pageURL: environment.url, credentials: credentials, redirect: redirect,
                                                 referrer: referrer, referrerPolicy: referrerPolicy)
        tasks[id] = Task { [weak self, network] in
            do {
                let response = try await network.request(url, method: method, headers: fields, body: body, context: httpContext)
                guard let self else { return }
                self.queue.async { [weak self] in
                    guard let self, !self.result.finished else { return }
                    self.tasks[id] = nil
                    if script {
                        let hash = SHA256.hash(data: response.data).map { String(format: "%02x", $0) }.joined()
                        guard response.status == 200, hash == self.environment.scriptSHA256[url.absoluteString] else {
                            self.reply(id, value: ["error": "script integrity mismatch"]); return
                        }
                        self.context?.evaluateScript(response.text, withSourceURL: URL(string: "https://reviewed-script.invalid/"))
                    }
                    var metadata: [String: Any] = ["status": response.status, "url": response.url.absoluteString,
                                                  "headers": response.headers, "body": response.data.base64EncodedString(), "redirected": response.redirected]
                    if let proof = self.observation?.register(response) { metadata["proof"] = proof.uuidString }
                    self.reply(id, value: metadata)
                }
            } catch {
                guard let self else { return }
                self.queue.async { [weak self] in
                    self?.tasks[id] = nil; self?.reply(id, value: ["error": error is CancellationError ? "cancelled" : "network request failed or policy limit"])
                }
            }
        }
    }

    private func reply(_ id: Int, value: [String: Any]) {
        guard !result.finished, let data = try? JSONSerialization.data(withJSONObject: value) else { return }
        context?.objectForKeyedSubscript("__tv_reply")?.call(withArguments: [id, String(decoding: data, as: UTF8.self)])
    }

    private final class ResultGate: @unchecked Sendable {
        private struct State { var continuation: CheckedContinuation<String, Error>?; var value: Result<String, Error>? }
        private let state = OSAllocatedUnfairLock(initialState: State())
        var finished: Bool { state.withLock { $0.value != nil } }
        func install(_ continuation: CheckedContinuation<String, Error>) -> Bool {
            let value = state.withLock { state -> Result<String, Error>? in
                if let value = state.value { return value }; state.continuation = continuation; return nil
            }
            if let value { continuation.resume(with: value); return false }; return true
        }
        func finish(_ value: Result<String, Error>) -> Bool {
            let action = state.withLock { state -> (Bool, CheckedContinuation<String, Error>?) in
                guard state.value == nil else { return (false, nil) }
                state.value = value; let continuation = state.continuation; state.continuation = nil
                return (true, continuation)
            }
            action.1?.resume(with: value); return action.0
        }
    }
}
