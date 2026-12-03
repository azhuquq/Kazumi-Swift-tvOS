import AVFoundation
import Foundation
import Libmpv
import Metal
import Observation
import QuartzCore
import SwiftUI
import UIKit

@MainActor
@Observable
final class TVMPVPlaybackController {
    var tracks: [TVMediaTrack] = []
    var speed = 1.0
    var supportsSpeed = false
    var controlError: String?
    var status = "Not started"
    var time = 0.0
    var duration = 0.0
    var paused = false
    var videoReady = false
    var audioOutput = "unconfigured"
    var videoOutput = "unconfigured"
    private var handle: OpaquePointer?
    private var timer: Timer?
    private var retainedLayer: CAMetalLayer?
    private var request: TVPlaybackRequest?
    private var failed = false
    private var snapshotTick = 0
    private var restartSeen = false

    func log(_ message: String) {
        FileHandle.standardOutput.write(Data("MPV_PLAYBACK \(TVTrace.redact(message))\n".utf8))
    }

    func prepare(_ request: TVPlaybackRequest) {
        stop()
        self.request = request
        failed = false
        tracks = []; speed = 1; supportsSpeed = false; controlError = nil
        status = "Waiting for Metal surface"
        videoReady = false
        restartSeen = false
        time = 0
        duration = 0
        paused = false
        audioOutput = "unconfigured"
        videoOutput = "unconfigured"
    }

    func attach(_ layer: CAMetalLayer) {
        guard handle == nil, !failed, let request,
              layer.drawableSize.width > 1, layer.device != nil else { return }
        guard let core = mpv_create() else { status = "mpv_create failed"; failed = true; return }
        retainedLayer = layer
        handle = core
        var initialized = false
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
            var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
            try check(mpv_set_option(core, "wid", MPV_FORMAT_INT64, &wid), "wid")
            // These are the selected paths, verified again via current-vo/ao readback.
            // gpu-next owns its VO; no mpv_render_context is created in this path.
            var options = [("config", "no"), ("terminal", "no"), ("vo", "gpu-next"),
                           ("gpu-api", "vulkan"), ("gpu-context", "moltenvk"),
                           ("input-default-bindings", "no"), ("input-vo-keyboard", "no"),
                           ("keep-open", "yes"), ("idle", "yes"), ("ao", "audiounit")]
            #if targetEnvironment(simulator)
            options.append(("hwdec", "no"))
            #else
            options.append(("hwdec", "videotoolbox"))
            #endif
            for (name, value) in options {
                try check(mpv_set_option_string(core, name, value), "\(name)=\(value)")
            }
            try setHeaders(request.httpHeaders, core: core)
            if let start = request.startPosition, start.isFinite, start >= 0 {
                try check(mpv_set_option_string(core, "start", String(start)), "start")
            }
            mpv_request_log_messages(core, "v")
            try check(mpv_initialize(core), "initialize")
            initialized = true
            log("core initialized; ao-list=\(list("ao-list")); vo-list=\(list("vo-list")); layer=\(layer.drawableSize)")
            try command(["loadfile", request.url.isFileURL ? request.url.path : request.url.absoluteString, "replace"])
            status = "Loading media"
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.poll() }
            }
        } catch {
            status = error.localizedDescription
            log("FAILED \(status)")
            failed = true
            self.request = nil
            handle = nil
            if initialized { mpv_terminate_destroy(core) } else { mpv_destroy(core) }
            retainedLayer = nil
            try? AVAudioSession.sharedInstance().setActive(false)
        }
    }

    private func setHeaders(_ headers: [String: String], core: OpaquePointer) throws {
        let fields = try headers.sorted(by: { $0.key < $1.key }).map { key, value -> String in
            let validName = !key.isEmpty && key.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || Array("!#$%&'*+-.^_`|~".utf8).contains($0)
            }
            guard validName, !value.contains("\r"), !value.contains("\n") else {
                throw NSError(domain: "MPV", code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid HTTP header"])
            }
            return "\(key): \(value)"
        }
        guard !fields.isEmpty else { return }
        let strings = fields.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        var nodes = strings.map { text -> mpv_node in
            var node = mpv_node(); node.format = MPV_FORMAT_STRING; node.u.string = text
            return node
        }
        let code: Int32 = nodes.withUnsafeMutableBufferPointer { values in
            var list = mpv_node_list(num: Int32(values.count), values: values.baseAddress, keys: nil)
            return withUnsafeMutablePointer(to: &list) { pointer in
                var root = mpv_node(); root.format = MPV_FORMAT_NODE_ARRAY; root.u.list = pointer
                return mpv_set_option(core, "http-header-fields", MPV_FORMAT_NODE, &root)
            }
        }
        try check(code, "http-header-fields")
    }

    private func check(_ code: Int32, _ operation: String) throws {
        if code < 0 {
            throw NSError(domain: "MPV", code: Int(code), userInfo: [NSLocalizedDescriptionKey:
                "\(operation): \(String(cString: mpv_error_string(code))) (\(code))"])
        }
    }

    private func command(_ args: [String]) throws {
        guard let core = handle else { return }
        let strings = args.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        var pointers = strings.map { $0.map { UnsafePointer($0) } }
        pointers.append(nil)
        try check(mpv_command(core, &pointers), args[0])
    }

    func togglePause() {
        guard handle != nil else { return }
        do {
            if flag("eof-reached") {
                try command(["seek", "0", "absolute+exact"])
                try command(["set", "pause", "no"])
            } else {
                try command(["cycle", "pause"])
            }
            log("CONTROL toggle-pause")
        }
        catch { log("CONTROL FAILED \(error)") }
    }

    func seek(_ seconds: Int) {
        guard handle != nil else { return }
        do { try command(["seek", String(seconds), "relative+exact"]); log("CONTROL seek \(seconds)") }
        catch { log("CONTROL FAILED \(error)") }
    }

    // Explicit controls/readback for the isolated AVKit shell. Initialization, VO and
    // teardown are deliberately unchanged; these also avoid toggle/readback races.
    func setPaused(_ value: Bool) throws {
        guard handle != nil else { throw NSError(domain: "MPV", code: -1) }
        try command(["set", "pause", value ? "yes" : "no"])
        log("BRIDGE set-pause=\(value)")
    }

    func seekAbsolute(_ seconds: Double) throws {
        guard handle != nil, seconds.isFinite else { throw NSError(domain: "MPV", code: -1) }
        try command(["seek", String(max(0, seconds)), "absolute+exact"])
        log("BRIDGE absolute-seek=\(seconds)")
    }

    var bridgeState: TVMPVBridgeState {
        TVMPVBridgeState(ready: handle != nil && videoReady && !failed,
                         time: number("time-pos"), duration: number("duration"),
                         paused: flag("pause"), seeking: flag("seeking"),
                         buffering: flag("paused-for-cache"), eof: flag("eof-reached"),
                         seekable: flag("seekable"), rate: number("speed"),
                         error: failed ? status : nil)
    }

    func setBridgeRate(_ value: Double) throws {
        guard handle != nil, value.isFinite, (0.5...2).contains(value) else { throw NSError(domain: "MPV", code: -1) }
        try command(["set", "speed", String(value)])
    }

    func setSpeed(_ value: Double) {
        guard handle != nil, supportsSpeed, (0.5...2).contains(value) else { return }
        do { try command(["set", "speed", String(value)]); speed = number("speed"); controlError = nil; log("CONTROL speed=\(speed)") }
        catch { controlError = error.localizedDescription }
    }

    func selectTrack(_ track: TVMediaTrack?, type: String) {
        guard handle != nil, ["audio", "sub"].contains(type), track?.type == type || (track == nil && type == "sub") else { return }
        do {
            try command(["set", type == "sub" ? "sid" : "aid", track.map { String($0.rawID) } ?? "no"])
            refreshTracks(); controlError = nil
            log("CONTROL track type=\(type) selected=\(track?.rawID ?? -1)")
        } catch { controlError = error.localizedDescription }
    }

    private func refreshTracks() {
        guard let core = handle else { return }
        var root = mpv_node()
        guard mpv_get_property(core, "track-list", MPV_FORMAT_NODE, &root) >= 0 else { return }
        defer { mpv_free_node_contents(&root) }
        guard root.format == MPV_FORMAT_NODE_ARRAY, let array = root.u.list?.pointee, let values = array.values else { return }
        var result: [TVMediaTrack] = []
        for index in 0..<Int(array.num) {
            let node = values[index]
            guard node.format == MPV_FORMAT_NODE_MAP, let map = node.u.list?.pointee,
                  let fields = map.values, let keys = map.keys else { continue }
            var dict: [String: mpv_node] = [:]
            for i in 0..<Int(map.num) { if let key = keys[i] { dict[String(cString: key)] = fields[i] } }
            func text(_ key: String) -> String {
                guard let n = dict[key], n.format == MPV_FORMAT_STRING, let p = n.u.string else { return "" }
                return String(cString: p)
            }
            let type = text("type")
            guard ["audio", "sub"].contains(type), let id = dict["id"], id.format == MPV_FORMAT_INT64 else { continue }
            let selected = dict["selected"].map { $0.format == MPV_FORMAT_FLAG && $0.u.flag != 0 } ?? false
            result.append(TVMediaTrack(rawID: Int(id.u.int64), type: type, title: text("title"), language: text("lang"), selected: selected))
        }
        if result != tracks { tracks = result; log("TRACKS audio=\(result.filter { $0.type == "audio" }.count) subtitles=\(result.filter { $0.type == "sub" }.count)") }
    }

    private func string(_ name: String) -> String {
        guard let core = handle, let value = mpv_get_property_string(core, name) else { return "unavailable" }
        defer { mpv_free(value) }
        return String(cString: value)
    }

    private func list(_ name: String) -> String {
        guard let core = handle else { return "unavailable" }
        var node = mpv_node()
        guard mpv_get_property(core, name, MPV_FORMAT_NODE, &node) >= 0 else { return "unavailable" }
        defer { mpv_free_node_contents(&node) }
        func describe(_ value: mpv_node) -> String {
            if value.format == MPV_FORMAT_STRING, let text = value.u.string { return String(cString: text) }
            if value.format == MPV_FORMAT_NODE_ARRAY || value.format == MPV_FORMAT_NODE_MAP,
               let items = value.u.list?.pointee, let values = items.values {
                return (0..<Int(items.num)).map { index in
                    let text = describe(values[index])
                    if value.format == MPV_FORMAT_NODE_MAP, let key = items.keys?[index] {
                        return "\(String(cString: key))=\(text)"
                    }
                    return text
                }.joined(separator: "; ")
            }
            return "format:\(value.format.rawValue)"
        }
        return describe(node)
    }

    private func number(_ name: String) -> Double {
        guard let core = handle else { return 0 }
        var result = 0.0
        _ = mpv_get_property(core, name, MPV_FORMAT_DOUBLE, &result)
        return result
    }

    private func flag(_ name: String) -> Bool {
        guard let core = handle else { return false }
        var result: Int32 = 0
        _ = mpv_get_property(core, name, MPV_FORMAT_FLAG, &result)
        return result != 0
    }

    private func poll() {
        guard let core = handle else { return }
        // Consume event data immediately, on the same thread as mpv_wait_event.
        for _ in 0..<100 {
            guard let event = mpv_wait_event(core, 0), event.pointee.event_id != MPV_EVENT_NONE else { break }
            switch event.pointee.event_id {
            case MPV_EVENT_LOG_MESSAGE:
                if let data = event.pointee.data {
                    let message = data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                    log("[\(String(cString: message.prefix))][\(String(cString: message.level))] \(String(cString: message.text).trimmingCharacters(in: .newlines))")
                }
            case MPV_EVENT_PLAYBACK_RESTART:
                restartSeen = true
                log("EVENT playback-restart")
            case MPV_EVENT_FILE_LOADED:
                log("EVENT file-loaded")
            case MPV_EVENT_END_FILE:
                if let data = event.pointee.data {
                    let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    log("EVENT end-file reason=\(end.reason.rawValue) error=\(end.error)")
                    if end.error < 0 {
                        failed = true
                        status = "Playback failed: \(String(cString: mpv_error_string(end.error)))"
                    }
                }
            default: break
            }
        }
        time = number("time-pos")
        duration = number("duration")
        paused = flag("pause")
        videoOutput = string("current-vo")
        audioOutput = string("current-ao")
        let ready = restartSeen && flag("vo-configured") && number("video-params/w") > 0
        if ready && !videoReady {
            videoReady = true
            log("FIRST_FRAME_EQUIVALENT playback-restart + vo-configured + video-params; vo=\(videoOutput) ao=\(audioOutput)")
        }
        if ready && !failed { status = paused ? "Paused" : (flag("eof-reached") ? "Ended" : "Playing") }
        snapshotTick += 1
        if snapshotTick % 10 == 0 {
            refreshTracks()
            let value = number("speed")
            supportsSpeed = value > 0
            if supportsSpeed { speed = value }
            log("STATE time=\(time) duration=\(duration) paused=\(paused) vo=\(videoOutput) ao=\(audioOutput) audio-params=\(string("audio-params"))")
        }
    }

    var diagnosticSessionID = UUID()

    func stop(reason: String = "unspecified") {
        log("STOP session=\(diagnosticSessionID) reason=\(reason) hasCore=\(handle != nil)")
        guard handle != nil || request != nil else { return }
        timer?.invalidate()
        timer = nil
        request = nil
        if let core = handle {
            handle = nil
            // Keep the layer alive until VO and its render thread have shut down.
            mpv_terminate_destroy(core)
            log("DESTROYED core; Metal layer may now detach")
        }
        retainedLayer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        status = "Stopped"
    }
}

struct TVMPVBridgeState {
    let ready: Bool
    let time: Double
    let duration: Double
    let paused: Bool
    let seeking: Bool
    let buffering: Bool
    let eof: Bool
    let seekable: Bool
    let rate: Double
    let error: String?
}

final class PlaybackMetalView: UIView {
    let videoLayer = CAMetalLayer()
    var onReady: ((CAMetalLayer) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        videoLayer.delegate = nil
        videoLayer.device = MTLCreateSystemDefaultDevice()
        videoLayer.pixelFormat = .bgra8Unorm
        videoLayer.framebufferOnly = true
        videoLayer.isOpaque = true
        layer.addSublayer(videoLayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        let scale = max(1, traitCollection.displayScale)
        videoLayer.contentsScale = scale
        videoLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        CATransaction.commit()
        if window != nil { onReady?(videoLayer) }
    }
    override func didMoveToWindow() { super.didMoveToWindow(); setNeedsLayout() }
}

struct PlaybackSurface: UIViewRepresentable {
    let session: TVMPVPlaybackController
    func makeUIView(context: Context) -> PlaybackMetalView {
        let view = PlaybackMetalView()
        view.onReady = { [weak session] layer in session?.attach(layer) }
        return view
    }
    func updateUIView(_ uiView: PlaybackMetalView, context: Context) {}
    static func dismantleUIView(_ uiView: PlaybackMetalView, coordinator: ()) { uiView.onReady = nil }
}
