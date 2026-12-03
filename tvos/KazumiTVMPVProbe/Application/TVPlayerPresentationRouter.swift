import Observation
import SwiftUI
import UIKit

enum TVPlayerPresentationStyle: String, CaseIterable, Identifiable {
    case original, avkitShell
    static let preferenceKey = "kazumiTV.playerPresentation.v1"
    var id: String { rawValue }
    var title: String { self == .original ? "Original Player" : "AVKit Shell (Experimental)" }
    static var saved: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? .original
    }
}

struct TVPlayerPresentation: Identifiable {
    let id = UUID()
    let sessionID = UUID()
    let style: TVPlayerPresentationStyle
    let request: TVPlaybackRequest
    let shellRequest: ShellPlaybackRequest?
    let original: TVMPVPlaybackController?
}

/// Serial presentation boundary. A replacement waits for fullScreenCover.onDismiss,
/// so the outgoing SwiftUI view cannot later stop the next Original session.
@MainActor @Observable
final class TVPlayerPresentationRouter {
    private(set) var presented: TVPlayerPresentation?
    var error: String?
    @ObservationIgnored private var shell: ShellFeaturePlayer?
    @ObservationIgnored private var awaitingDismissal = false
    @ObservationIgnored private var pending: (TVPlaybackRequest, TVPlayerPresentationStyle)?

    @ObservationIgnored private var opens = 0
    private func trace(_ event: String) { NSLog("B33 ROUTER %@ request=%@ session=%@ opens=%d dismissing=%d", event, presented?.id.uuidString ?? "none", presented?.sessionID.uuidString ?? "none", opens, awaitingDismissal) }

    func open(_ request: TVPlaybackRequest) {
        opens += 1; trace("open")
        if let item = presented, (try? request.preparedForMPV()) == item.request {
            trace("open duplicate ignored"); return
        }
        let style = TVPlayerPresentationStyle.saved // freeze selection at opening, not during playback
        if presented != nil || awaitingDismissal {
            pending = (request, style)
            dismiss()
        } else { begin(request, style: style) }
    }

    private func begin(_ request: TVPlaybackRequest, style: TVPlayerPresentationStyle) {
        stopEngines()
        do {
            let media = try request.preparedForMPV()
            let shellRequest = style == .avkitShell ? try ShellPlaybackRequest(request: request) : nil
            let original = style == .original ? TVMPVPlaybackController() : nil
            let item = TVPlayerPresentation(style: style, request: media, shellRequest: shellRequest, original: original)
            original?.diagnosticSessionID = item.sessionID
            original?.prepare(media)
            presented = item
            trace("prepare")
        } catch { self.error = "播放请求无效，请检查地址、Cookie 或起始位置。" }
    }

    func dismiss(id: UUID? = nil, discardPending: Bool = false) {
        trace("dismiss callerID=\(id?.uuidString ?? "binding")")
        if let id, presented?.id != id { return }
        if discardPending { pending = nil }
        stopEngines()
        if presented != nil { awaitingDismissal = true; presented = nil }
    }

    func didDismiss() {
        trace("cover.onDismiss")
        guard awaitingDismissal else { trace("stale cover.onDismiss ignored"); return }
        awaitingDismissal = false
        if let next = pending {
            pending = nil
            begin(next.0, style: next.1)
        }
    }

    private func stopEngines() {
        shell?.stop(); shell = nil
        presented?.original?.stop(reason: "Router.stopEngines")
    }

    func makeShell(for item: TVPlayerPresentation) -> ShellFeaturePlayer? {
        guard presented?.id == item.id, let input = item.shellRequest else { return nil }
        shell?.stop()
        let player = ShellFeaturePlayer(request: input)
        player.onClose = { [weak self] in self?.dismiss(id: item.id) }
        player.onPlaybackEnded = { [weak self] in self?.dismiss(id: item.id) }
        shell = player
        return player
    }
}

struct TVPlayerPresentationView: View {
    let item: TVPlayerPresentation
    let router: TVPlayerPresentationRouter
    var body: some View {
        Group {
            switch item.style {
            case .original:
                if let original = item.original {
                TVPlayerView(session: original, request: item.request) { router.dismiss(id: item.id) }
                    .task {
                        // EOF routing only; Original controls and MPV keep-open settings stay unchanged.
                        while !Task.isCancelled {
                            guard router.presented?.id == item.id else { return }
                            let state = original.bridgeState
                            if state.ready, state.eof, !item.request.isLive { NSLog("B33 EOF session=%@", item.sessionID.uuidString); router.dismiss(id: item.id); return }
                            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                        }
                    }
                }
            case .avkitShell:
                TVAVKitShellSurface(item: item, router: router).ignoresSafeArea()
            }
        }
    }
}

private struct TVAVKitShellSurface: UIViewControllerRepresentable {
    let item: TVPlayerPresentation
    let router: TVPlayerPresentationRouter
    func makeUIViewController(context: Context) -> UIViewController {
        router.makeShell(for: item) ?? UIViewController()
    }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: ()) {
        (uiViewController as? ShellFeaturePlayer)?.stop()
    }
}
