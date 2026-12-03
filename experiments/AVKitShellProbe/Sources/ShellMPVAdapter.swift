import Foundation
import UIKit

// Reuse the validated core and Metal view; no second MPV instance or render pipeline.
@MainActor
@objcMembers
public final class ShellMPVAdapter: NSObject {
    private let session = TVMPVPlaybackController()
    private let metalView = PlaybackMetalView()
    public var renderView: UIView { metalView }
    private var diagnostics: Timer?

    @nonobjc var state: TVMPVBridgeState { session.bridgeState }
    @nonobjc func setPaused(_ value: Bool) throws { try session.setPaused(value) }
    @nonobjc func seekAbsolute(_ seconds: Double) throws { try session.seekAbsolute(seconds) }

    @nonobjc var tracks: [TVMediaTrack] { session.tracks }
    @nonobjc func setRate(_ value: Double) throws { try session.setBridgeRate(value) }
    @nonobjc func selectTrack(id: Int?, type: String) {
        session.selectTrack(session.tracks.first { $0.type == type && $0.rawID == id }, type: type)
    }
    @nonobjc var controlError: String? { session.controlError }

    public convenience init(mediaURL: URL) {
        self.init(request: TVPlaybackRequest(url: mediaURL))
    }

    @nonobjc init(request: TVPlaybackRequest) {
        super.init()

        renderView.isUserInteractionEnabled = false
        renderView.accessibilityElementsHidden = true
        session.prepare(request)
        NSLog("B2 MPV request accepted scheme=%@; URL/headers withheld", request.url.scheme ?? "unknown")
        metalView.onReady = { [weak self] layer in self?.session.attach(layer) }
        diagnostics = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                NSLog("B0 MPV status=%@ time=%.3f duration=%.3f firstFrame=%d vo=%@ ao=%@ drawable=%@",
                      self.session.status, self.session.time, self.session.duration, self.session.videoReady,
                      self.session.videoOutput, self.session.audioOutput,
                      String(describing: self.metalView.videoLayer.drawableSize))
            }
        }
    }

    public func stop() {
        diagnostics?.invalidate()
        diagnostics = nil
        metalView.onReady = nil
        // The shared controller retains CAMetalLayer until mpv_terminate_destroy completes.
        session.stop()
        renderView.removeFromSuperview()
        NSLog("B0 MPV stopped and core destroyed before render view detached")
    }
}
