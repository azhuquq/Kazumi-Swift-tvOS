import Foundation
import os

struct TVMediaCandidate: Sendable, Equatable {
    enum Source: String, Sendable { case response, xhr, dom }
    enum Format: String, Sendable { case hls, video }
    let url: URL
    let source: Source
    let frameOrigin: String
    let pageOrigin: String
    let sessionID: UUID
    let generationID: UInt64
    let mimeType: String?
    let httpStatus: Int?
    let format: Format
    let detectionEvidence: String
}

/// One owner can replace its active resolution. Old callbacks cannot write into the new generation.
final class TVMediaObservationSink: @unchecked Sendable {
    struct Identity: Sendable, Equatable { let id: UUID; let generation: UInt64 }
    struct Proof: Sendable {
        let frameID: UUID
        let url: URL
        let status: Int
        let mime: String?
        let manifest: Bool
    }
    private struct State {
        var generation: UInt64 = 0
        var active: Identity?
        var seen = Set<URL>()
        var first: TVMediaCandidate?
        var proofs: [UUID: Proof] = [:]
        var consumed = false
        var pageOrigin = ""
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func begin(page: URL) -> TVMediaObservationSession {
        let identity = state.withLock { state in
            state.generation &+= 1
            let identity = Identity(id: UUID(), generation: state.generation)
            state.active = identity; state.seen.removeAll(); state.proofs.removeAll(); state.first = nil; state.consumed = false
            state.pageOrigin = TVJavaScriptNetworkPolicy.origin(page)
            return identity
        }
        return TVMediaObservationSession(owner: self, identity: identity, page: page)
    }

    fileprivate func cancel(_ identity: Identity) {
        state.withLock { state in
            guard state.active == identity else { return }
            state.active = nil; state.proofs.removeAll(); state.first = nil; state.seen.removeAll()
        }
    }
    fileprivate func active(_ identity: Identity) -> Bool { state.withLock { $0.active == identity } }
    fileprivate func first(_ identity: Identity) -> TVMediaCandidate? { state.withLock { $0.active == identity ? $0.first : nil } }
    fileprivate func updatePage(_ identity: Identity, url: URL) {
        state.withLock { if $0.active == identity { $0.pageOrigin = TVJavaScriptNetworkPolicy.origin(url) } }
    }
    var consumedCount: Int { state.withLock { $0.consumed ? 1 : 0 } }
    fileprivate func consume(_ identity: Identity) -> TVMediaCandidate? {
        state.withLock { state in
            guard state.active == identity, !state.consumed, let candidate = state.first else { return nil }
            state.consumed = true
            TVTrace.log("CommonParser", "resolver-consumed", "session=\(identity.id) generation=\(identity.generation) source=\(candidate.source.rawValue) format=\(candidate.format.rawValue)")
            return candidate
        }
    }

    fileprivate func register(_ response: TVJavaScriptNetworkResponse, frame: TVMediaObservationFrame) -> UUID? {
        state.withLock { state in
            guard state.active == frame.session.identity, state.proofs.count < 32 else { return nil }
            let id = UUID()
            let prefix = String(decoding: response.data.prefix(1024), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
            state.proofs[id] = Proof(frameID: frame.id, url: response.url, status: response.status,
                                     mime: response.headers["content-type"]?.lowercased().components(separatedBy: ";").first,
                                     manifest: prefix.hasPrefix("#EXTM3U"))
            return id
        }
    }

    fileprivate func submit(_ payload: String, frame: TVMediaObservationFrame) -> Bool {
        guard payload.utf8.count <= 32768, let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let raw = object["url"], raw.utf8.count <= 16384, var parts = URLComponents(string: raw),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host != nil,
              parts.user == nil, parts.password == nil,
              let source = object["source"].flatMap(TVMediaCandidate.Source.init(rawValue:)) else { return false }
        parts.fragment = nil
        guard let url = parts.url, !Self.isAdvertisement(url) else { return false }
        return state.withLock { state in
            guard state.active == frame.session.identity, !state.seen.contains(url) else { return false }
            var mime: String?, status: Int?, format: TVMediaCandidate.Format, evidence: String
            if source == .dom {
                guard let direct = TVMediaDocument.directMedia(url), direct == url else { return false }
                format = url.pathExtension.lowercased() == "m3u8" ? .hls : .video
                evidence = "dom-http-media-extension"
            } else {
                guard let token = object["proof"].flatMap(UUID.init(uuidString:)), let proof = state.proofs[token],
                      proof.frameID == frame.id, proof.url == url, (200..<300).contains(proof.status), proof.manifest else { return false }
                // A JSON/protobuf document with a misleading body is never a manifest candidate.
                guard proof.mime.map({ !$0.contains("json") && !$0.contains("protobuf") && !$0.contains("html") }) ?? true else { return false }
                mime = proof.mime; status = proof.status; format = .hls; evidence = "native-body-prefix-EXTM3U"
            }
            let candidate = TVMediaCandidate(url: url, source: source,
                frameOrigin: TVJavaScriptNetworkPolicy.origin(frame.url), pageOrigin: state.pageOrigin,
                sessionID: frame.session.identity.id, generationID: frame.session.identity.generation,
                mimeType: mime, httpStatus: status, format: format, detectionEvidence: evidence)
            state.seen.insert(url)
            if state.first == nil {
                state.first = candidate
                TVTrace.log("CommonParser", "candidate", "session=\(candidate.sessionID) generation=\(candidate.generationID) source=\(source.rawValue) format=\(format.rawValue) evidence=\(evidence)")
            }
            return true
        }
    }

    private static func isAdvertisement(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return ["googleads", "googlesyndication", "doubleclick", "adtrafficquality"].contains(where: host.contains) ||
            host.split(separator: ".").contains("ads") || url.path.lowercased().split(separator: "/").contains("ads")
    }
}

final class TVMediaObservationSession: Sendable {
    fileprivate let owner: TVMediaObservationSink
    fileprivate let identity: TVMediaObservationSink.Identity
    let page: URL
    var id: UUID { identity.id }
    var generation: UInt64 { identity.generation }
    var isActive: Bool { owner.active(identity) }
    var firstCandidate: TVMediaCandidate? { owner.first(identity) }
    func consumeFirst() -> TVMediaCandidate? { owner.consume(identity) }
    func didNavigateRoot(to url: URL) { owner.updatePage(identity, url: url) }
    fileprivate init(owner: TVMediaObservationSink, identity: TVMediaObservationSink.Identity, page: URL) {
        self.owner = owner; self.identity = identity; self.page = page
    }
    func frame(_ url: URL) -> TVMediaObservationFrame { TVMediaObservationFrame(id: UUID(), session: self, url: url) }
    func cancel() { owner.cancel(identity) }
    deinit { owner.cancel(identity) }
}

struct TVMediaObservationFrame: Sendable {
    let id: UUID
    let session: TVMediaObservationSession
    let url: URL
    func register(_ response: TVJavaScriptNetworkResponse) -> UUID? { session.owner.register(response, frame: self) }
    @discardableResult func submit(_ payload: String) -> Bool { session.owner.submit(payload, frame: self) }
}
