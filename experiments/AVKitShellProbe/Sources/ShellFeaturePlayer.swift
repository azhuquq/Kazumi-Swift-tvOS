import AVKit
import UIKit

@MainActor
@objc(ShellFeatureLauncher)
public final class ShellFeatureLauncher: UIViewController {
    private var host: ShellFeaturePlayer?
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let title = UILabel()
        title.text = "Kazumi · AVKit + MPV Shell"
        title.font = .systemFont(ofSize: 48, weight: .bold)
        title.textColor = .white
        let local = UIButton(type: .system)
        local.setTitle("Play bundled MP4", for: .normal)
        local.addAction(UIAction { [weak self] _ in
            guard let url = Bundle.main.url(forResource: "phase1-test", withExtension: "mp4"),
                  let request = try? ShellPlaybackRequest(request: TVPlaybackRequest(url: url, title: "MPV local test", episodeName: "12 second fixture")) else { return }
            self?.open(request)
        }, for: .primaryActionTriggered)
        let network = UIButton(type: .system)
        network.setTitle("Open HTTP(S) / HLS URL", for: .normal)
        network.addAction(UIAction { [weak self] _ in self?.askForURL() }, for: .primaryActionTriggered)
        let stack = UIStackView(arrangedSubviews: [title, local, network])
        stack.axis = .vertical; stack.spacing = 40; stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: view.centerXAnchor), stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
    }

    private func askForURL() {
        let alert = UIAlertController(title: "Open with MPV", message: "Use a trusted test source. URLs and headers are never sent to Shadow.", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "https://…"; $0.keyboardType = .URL; $0.autocapitalizationType = .none }
        for live in [false, true] {
            alert.addAction(UIAlertAction(title: live ? "Open as Live" : "Open as VOD / Unknown", style: .default) { [weak self, weak alert] _ in
                guard let text = alert?.textFields?.first?.text, let url = URL(string: text),
                      ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                      let request = try? ShellPlaybackRequest(request: TVPlaybackRequest(url: url, title: "Network media"), isLive: live) else { return }
                self?.open(request)
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    func open(_ request: ShellPlaybackRequest) {
        // Source replacement always tears down the previous bridge/core first.
        host?.stop()
        let player = ShellFeaturePlayer(request: request)
        host = player
        player.modalPresentationStyle = .fullScreen
        if presentedViewController != nil {
            dismiss(animated: false) { [weak self] in self?.present(player, animated: true) }
        } else { present(player, animated: true) }
    }

    @objc public func stopForBackground() {
        host?.stop(); host = nil
        dismiss(animated: false)
    }
}

/// Container, not an AVPlayerViewController subclass. Only noninteractive content
/// enters contentOverlayView; unknown-duration controls are sibling views.
@MainActor
final class ShellFeaturePlayer: UIViewController, @preconcurrency AVPlayerViewControllerDelegate {
    var onClose: (() -> Void)?
    var onPlaybackEnded: (() -> Void)?
    private let request: ShellPlaybackRequest
    private let avkit = AVPlayerViewController()
    private let shadow = AVPlayer()
    private let mpv: ShellMPVAdapter
    private var bridge: AVKitMPVBridge?
    private var timelineTask: Task<Void, Never>?
    private var timelineGeneration = 0
    private var timelineDuration: Double?
    private var stopped = false
    private var trackSignature = ""
    private var displayedMPVRate: Double?
    private var speedObservation: NSKeyValueObservation?
    private var timelineError: String?
    private var actionError: String?
    private let indicator = UIActivityIndicatorView(style: .large)
    private let message = UILabel()
    private let fallback = UIStackView()
    // Passive extension points, e.g. Danmaku/OSD. Never install interactive views here.
    let visualOverlay = UIView()

    init(request: ShellPlaybackRequest) {
        self.request = request
        mpv = ShellMPVAdapter(request: request.mediaRequest)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        shadow.isMuted = true
        shadow.allowsExternalPlayback = false
        shadow.audiovisualBackgroundPlaybackPolicy = .pauses
        avkit.player = shadow; avkit.delegate = self
        avkit.allowsPictureInPicturePlayback = false
        avkit.transportBarIncludesTitleView = true
        avkit.speeds = [0.5, 1, 1.5, 2].map { AVPlaybackSpeed(rate: Float($0), localizedName: "\($0)×") }
        addChild(avkit); pin(avkit.view, to: view); avkit.didMove(toParent: self)
        guard let overlay = avkit.contentOverlayView else { return }
        overlay.isUserInteractionEnabled = false
        pin(mpv.renderView, to: overlay)
        visualOverlay.isUserInteractionEnabled = false
        pin(visualOverlay, to: overlay)
        indicator.translatesAutoresizingMaskIntoConstraints = false
        message.translatesAutoresizingMaskIntoConstraints = false
        message.textColor = .white; message.numberOfLines = 3; message.textAlignment = .center
        message.font = .preferredFont(forTextStyle: .headline)
        visualOverlay.addSubview(indicator); visualOverlay.addSubview(message)
        NSLayoutConstraint.activate([indicator.centerXAnchor.constraint(equalTo: overlay.centerXAnchor), indicator.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            message.centerXAnchor.constraint(equalTo: overlay.centerXAnchor), message.topAnchor.constraint(equalTo: indicator.bottomAnchor, constant: 24),
            message.widthAnchor.constraint(lessThanOrEqualTo: overlay.widthAnchor, multiplier: 0.8)])
        fallback.axis = .horizontal; fallback.spacing = 35; fallback.translatesAutoresizingMaskIntoConstraints = false
        for (title, action) in [("Play / Pause", #selector(toggle)), ("Audio / Subtitles", #selector(showTracks)), ("Speed", #selector(showSpeed)), ("Restore Controls", #selector(clearNotice)), ("Back", #selector(close))] {
            let button = UIButton(type: .system); button.setTitle(title, for: .normal)
            button.addTarget(self, action: action, for: .primaryActionTriggered); fallback.addArrangedSubview(button)
        }
        view.addSubview(fallback)
        NSLayoutConstraint.activate([fallback.centerXAnchor.constraint(equalTo: view.centerXAnchor), fallback.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -40)])
        let bridge = AVKitMPVBridge(shadow: shadow, mpv: mpv)
        self.bridge = bridge
        bridge.onState = { [weak self] state, error in self?.update(state, error: error) }
        speedObservation = avkit.observe(\.selectedSpeed, options: [.new]) { controller, _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                NSLog("B33 AVKIT selectedSpeed=%.2f rate=%.2f defaultRate=%.2f",
                      controller.selectedSpeed?.rate ?? -1, controller.player?.rate ?? -1, controller.player?.defaultRate ?? -1)
            }
        }
    }

    private func pin(_ child: UIView, to parent: UIView) {
        child.translatesAutoresizingMaskIntoConstraints = false; parent.addSubview(child)
        NSLayoutConstraint.activate([child.leadingAnchor.constraint(equalTo: parent.leadingAnchor), child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.topAnchor.constraint(equalTo: parent.topAnchor), child.bottomAnchor.constraint(equalTo: parent.bottomAnchor)])
    }

    private func update(_ state: TVMPVBridgeState, error: String?) {
        guard !stopped else { return }
        if state.ready, state.eof, !request.isLive, let onPlaybackEnded {
            stop(); onPlaybackEnded(); return
        }
        let error = error ?? timelineError ?? actionError
        let loading = error == nil && (!state.ready || state.buffering || state.seeking)
        if loading { indicator.startAnimating() } else { indicator.stopAnimating() }
        message.text = error == nil ? (loading ? "Loading…" : nil) : "Playback error · \(error!)"
        let finite = !request.isLive && state.duration.isFinite && state.duration > 0
        bridge?.allowsSeeking = finite && state.seekable
        avkit.requiresLinearPlayback = !finite || !state.seekable
        // A stopped Shadow clock cannot express MPV's independent buffering intent.
        // Give focus to explicit MPV controls during stalls instead of a misleading Play state.
        let nativeControls = finite && error == nil && !state.buffering && !state.seeking
        avkit.showsPlaybackControls = nativeControls
        fallback.isHidden = nativeControls
        let desired = finite ? state.duration : nil
        if desired == nil, timelineDuration != nil {
            timelineTask?.cancel(); timelineGeneration += 1; timelineDuration = nil
            bridge?.installTimeline(nil)
        } else if let duration = desired, timelineDuration.map({ abs($0 - duration) > 0.5 }) ?? true {
            timelineDuration = duration
            timelineGeneration += 1
            let generation = timelineGeneration
            timelineTask?.cancel()
            let title = request.seriesTitle ?? request.mediaRequest.title
            let subtitle = request.mediaRequest.episodeName
            timelineTask = Task { [weak self] in
                do {
                    let item = try await ShadowTimeline.make(duration: duration, title: title, subtitle: subtitle)
                    guard let self, !Task.isCancelled, !self.stopped, self.timelineGeneration == generation else { return }
                    self.bridge?.installTimeline(item)
                } catch {
                    guard let self, !Task.isCancelled, self.timelineGeneration == generation else { return }
                    self.timelineError = "Shadow timeline unavailable; MPV continues."
                    self.message.text = self.timelineError
                    self.fallback.isHidden = false
                }
            }
        }
        // Only an acknowledged MPV rate CHANGE writes back to AVKit. An ordinary
        // SwiftUI/state refresh must never overwrite an in-flight native selection.
        if displayedMPVRate != state.rate,
           let speed = avkit.speeds.first(where: { abs(Double($0.rate) - state.rate) < 0.001 }) {
            displayedMPVRate = state.rate
            bridge?.synchronizeNativeUI { avkit.selectSpeed(speed) }
            NSLog("B33 SPEED source=MPV-readback selected=%.2f mpv=%.2f", avkit.selectedSpeed?.rate ?? -1, state.rate)
        }
        let signature = String(describing: mpv.tracks)
        if signature != trackSignature {
            trackSignature = signature
            let tracks = UIMenu(title: "Kazumi MPV Tracks", image: UIImage(systemName: "captions.bubble"),
                                identifier: UIMenu.Identifier("dev.kazumi.mpv.tracks"),
                                children: [trackMenu(type: "audio", title: "Audio Tracks"), trackMenu(type: "sub", title: "Subtitle Tracks")])
            avkit.transportBarCustomMenuItems = [tracks]
            NSLog("B33 TRACKS registered main=%d entries=%d identifier=dev.kazumi.mpv.tracks", Thread.isMainThread, mpv.tracks.count)
        }
    }

    private func trackMenu(type: String, title: String) -> UIMenu {
        var actions = mpv.tracks.filter { $0.type == type }.map { track in
            UIAction(title: [track.title.isEmpty ? "Track \(track.rawID)" : track.title, track.language].filter { !$0.isEmpty }.joined(separator: " · "), state: track.selected ? .on : .off) { [weak self] _ in
                NSLog("B33 TRACKS action type=%@ id=%d", type, track.rawID)
                self?.mpv.selectTrack(id: track.rawID, type: type)
                self?.actionError = self?.mpv.controlError
            }
        }
        if type == "sub" {
            actions.insert(UIAction(title: "Off", state: mpv.tracks.contains { $0.type == "sub" && $0.selected } ? .off : .on) { [weak self] _ in NSLog("B33 TRACKS action subtitles-off"); self?.mpv.selectTrack(id: nil, type: "sub") }, at: 0)
        }
        let count = mpv.tracks.filter { $0.type == type }.count
        if count == 0 { actions.append(UIAction(title: "No \(title.lowercased()) available", attributes: .disabled) { _ in }) }
        else if type == "audio", count == 1 { actions.append(UIAction(title: "No alternative audio tracks", attributes: .disabled) { _ in }) }
        return UIMenu(title: title, children: actions)
    }

    @objc private func toggle() { try? mpv.setPaused(!mpv.state.paused) }
    @objc private func clearNotice() {
        bridge?.clearControlError(); actionError = nil
        if timelineError != nil { timelineError = nil; timelineDuration = nil }
        // Fatal MPV errors remain visible from core readback; reopen the source to retry.
    }
    @objc private func showSpeed() {
        let picker = UIAlertController(title: "MPV speed", message: nil, preferredStyle: .actionSheet)
        for rate in [0.5, 1.0, 1.5, 2.0] {
            picker.addAction(UIAlertAction(title: "\(rate)×", style: .default) { [weak self] _ in self?.bridge?.setPlaybackRate(rate) })
        }
        picker.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(picker, animated: true)
    }
    @objc private func close() {
        let completion = onClose
        stop()
        if let completion { completion() } else { dismiss(animated: true) }
    }
    @objc private func showTracks() {
        let picker = UIAlertController(title: "MPV tracks", message: nil, preferredStyle: .actionSheet)
        for track in mpv.tracks {
            picker.addAction(UIAlertAction(title: "\(track.type) · \(track.title) \(track.language) #\(track.rawID)", style: .default) { [weak self] _ in self?.mpv.selectTrack(id: track.rawID, type: track.type) })
        }
        picker.addAction(UIAlertAction(title: "Subtitles Off", style: .default) { [weak self] _ in self?.mpv.selectTrack(id: nil, type: "sub") })
        picker.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(picker, animated: true)
    }

    func playerViewController(_ playerViewController: AVPlayerViewController, timeToSeekAfterUserNavigatedFrom oldTime: CMTime, to targetTime: CMTime) -> CMTime {
        CMTime(seconds: bridge?.nativeNavigation(from: oldTime.seconds, to: targetTime.seconds) ?? mpv.state.time, preferredTimescale: 600)
    }
    func playerViewController(_ playerViewController: AVPlayerViewController, willResumePlaybackAfterUserNavigatedFrom oldTime: CMTime, to targetTime: CMTime) {
        bridge?.nativeWillResume(from: oldTime.seconds, to: targetTime.seconds)
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .menu }) { close() } else { super.pressesBegan(presses, with: event) }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent || parent?.isBeingDismissed == true { stop() }
    }
    func playerViewControllerWillBeginDismissalTransition(_ playerViewController: AVPlayerViewController) { close() }
    func playerViewControllerDidEndDismissalTransition(_ playerViewController: AVPlayerViewController) { onClose?() }

    func stop() {
        guard !stopped else { return }; stopped = true
        onClose = nil; onPlaybackEnded = nil
        timelineGeneration += 1; timelineTask?.cancel(); timelineTask = nil
        speedObservation?.invalidate(); speedObservation = nil
        bridge?.invalidate(); bridge = nil
        mpv.stop() // retains CAMetalLayer until core/VO shutdown completes
        shadow.replaceCurrentItem(with: nil); avkit.player = nil
        NSLog("B2 shell stopped; task/observers/core/layer released in order")
    }
}
