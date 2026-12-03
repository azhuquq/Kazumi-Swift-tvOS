import SwiftUI

struct TVMediaTrack: Identifiable, Equatable {
    let rawID: Int
    let type: String
    let title: String
    let language: String
    let selected: Bool
    var id: String { "\(type):\(rawID)" }
    var label: String { [title, language].filter { !$0.isEmpty }.joined(separator: " · ").isEmpty ? "轨道 \(rawID)" : [title, language].filter { !$0.isEmpty }.joined(separator: " · ") }
}

struct TVPlayerView: View {
    let session: TVMPVPlaybackController
    let request: TVPlaybackRequest?
    let onBack: () -> Void
    @State private var controlsVisible = false
    @State private var options = false
    @State private var hideTask: Task<Void, Never>?
    @FocusState private var focus: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            PlaybackSurface(session: session).ignoresSafeArea()
            if !controlsVisible {
                Button { reveal() } label: { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(TVControlSurfaceStyle()).focusEffectDisabled().focused($focus, equals: "surface")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("显示播放控制")
            }
            if !session.videoReady {
                VStack(spacing: 20) {
                    if session.status == "Loading media" || session.status == "Waiting for Metal surface" { ProgressView() }
                    Text(session.status == "Loading media" ? "正在载入影片…" : session.status).font(.title3)
                    Button("返回", action: onBack)
                }.padding(40).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if controlsVisible {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(request?.title ?? "Kazumi TV").font(.title2.bold()).lineLimit(1)
                            Text(request?.episodeName ?? "").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(session.paused ? "已暂停" : session.status == "Ended" ? "播放结束" : "正在播放")
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: max(0, min(session.time, session.duration)), total: max(1, session.duration)).tint(.white)
                    HStack { Text(clock(session.time)); Spacer(); Text(clock(session.duration)) }
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    HStack(spacing: 32) {
                        playerButton("后退 10 秒", "gobackward.10", "backward") { session.seek(-10) }
                        playerButton(session.paused ? "继续" : "暂停", session.paused ? "play.fill" : "pause.fill", "play") { session.togglePause() }
                        playerButton("前进 10 秒", "goforward.10", "forward") { session.seek(10) }
                        Spacer()
                        playerButton("音轨与字幕", "slider.horizontal.3", "options") { options = true; hideTask?.cancel() }
                        playerButton("返回", "chevron.backward", "exit", action: onBack)
                    }.focusSection()
                }
                .padding(.horizontal, 76).padding(.bottom, 58).padding(.top, 100)
                .background { LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .onPlayPauseCommand { session.togglePause(); reveal() }
        .onMoveCommand { direction in
            if !controlsVisible {
                if direction == .left { session.seek(-10) }
                if direction == .right { session.seek(10) }
                reveal()
            } else { scheduleHide() }
        }
        .onExitCommand(perform: onBack)
        .onChange(of: focus) { _, _ in if controlsVisible { scheduleHide() } }
        .sheet(isPresented: $options) { TVPlaybackOptions(session: session) }
        .onChange(of: options) { _, value in if !value { reveal() } }
        .onAppear { focus = "surface" }
        .onDisappear { hideTask?.cancel(); session.stop(reason: "Original.onDisappear") }
    }
    private func playerButton(_ title: String, _ image: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button { action(); if key != "exit" && key != "options" { scheduleHide() } } label: {
            Label(title, systemImage: image).labelStyle(.iconOnly).frame(width: 55, height: 38)
        }.focused($focus, equals: key).accessibilityLabel(title)
    }
    private func reveal() { controlsVisible = true; focus = "play"; scheduleHide() }
    private func scheduleHide() {
        hideTask?.cancel()
        guard !options else { return }
        hideTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !options, session.videoReady else { return }
            controlsVisible = false; focus = "surface"
        }
    }
    private func clock(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.isFinite ? seconds : 0))
        return value >= 3600 ? String(format: "%d:%02d:%02d", value/3600, value/60%60, value%60) : String(format: "%d:%02d", value/60, value%60)
    }
}

/// A plain tvOS button still supplies a focused glass background on this SDK.
/// Keep Button's remote events while drawing only its transparent label.
private struct TVControlSurfaceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct TVPlaybackOptions: View {
    let session: TVMPVPlaybackController
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack { Text("播放选项").font(.largeTitle.bold()); Spacer(); Button("完成") { dismiss() } }
                if session.supportsSpeed {
                    Text("播放速度").font(.title2)
                    HStack(spacing: 24) {
                        ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { speed in
                            Button("\(session.speed == speed ? "✓ " : "")\(speed.formatted())×") { session.setSpeed(speed) }
                        }
                    }.focusSection()
                }
                Text("音讯轨道").font(.title2)
                ForEach(session.tracks.filter { $0.type == "audio" }) { track in
                    Button("\(track.selected ? "✓ " : "")\(track.label)") { session.selectTrack(track, type: "audio") }
                }
                if !session.tracks.contains(where: { $0.type == "audio" }) { Text("没有可选择的音轨").foregroundStyle(.secondary) }
                Text("字幕").font(.title2)
                if session.tracks.contains(where: { $0.type == "sub" }) {
                    Button("关闭字幕") { session.selectTrack(nil, type: "sub") }
                    ForEach(session.tracks.filter { $0.type == "sub" }) { track in
                        Button("\(track.selected ? "✓ " : "")\(track.label)") { session.selectTrack(track, type: "sub") }
                    }
                } else { Text("此媒体没有独立字幕轨道；画面内的烧录字幕不可切换。").foregroundStyle(.secondary) }
                if let error = session.controlError { Text(error).foregroundStyle(.orange) }
            }.padding(80)
        }.onExitCommand { dismiss() }
    }
}

struct PlaybackHome: View {
    var presentRequest: ((TVPlaybackRequest) -> Void)? = nil
    @State private var session = TVMPVPlaybackController()
    @State private var showingPlayer = false
    @State private var showingCore = false
    @State private var testResult = ""
    @State private var remoteURL = ""
    @State private var activeRequest: TVPlaybackRequest?
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focus: String?

    private func enter() {
        guard let url = Bundle.main.url(forResource: "phase1-test", withExtension: "mp4", subdirectory: "Media") else {
            testResult = "Missing phase1-test.mp4"
            session.log("FAILED missing fixture")
            return
        }
        play(TVPlaybackRequest(url: url, title: "Kazumi TV Test Pattern", episodeName: "Local MP4 · 12 seconds"))
    }
    private func play(_ request: TVPlaybackRequest) {
        if let presentRequest { presentRequest(request); return }
        activeRequest = request
        session.prepare(request)
        showingPlayer = true
    }
    private func leave() { session.stop(); showingPlayer = false; activeRequest = nil }
    private func playRemote() {
        guard let url = URL(string: remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            testResult = "Enter a valid HTTP or HTTPS media URL"
            return
        }
        play(TVPlaybackRequest(url: url, title: "Network Video"))
    }

    var body: some View {
        Group {
            if showingPlayer {
                TVPlayerView(session: session, request: activeRequest, onBack: leave)
            } else if showingCore {
                ProbeView().onExitCommand { showingCore = false }
            } else {
                VStack(spacing: 28) {
                    Text("Kazumi TV").font(.largeTitle)
                    Button("Play local test MP4") { enter() }
                        .accessibilityIdentifier("startPlayback").focused($focus, equals: "start")
                    TextField("HTTP / HTTPS MP4 or HLS URL", text: $remoteURL)
                        .frame(maxWidth: 1000)
                    Button("Play network video") { playRemote() }
                    Button("Core diagnostics") { showingCore = true }
                    Text(testResult)
                }
                .onAppear { focus = "start" }
            }
        }
        .task {
            guard presentRequest == nil, ProcessInfo.processInfo.arguments.contains("--playback-self-test") else { return }
            var passed = true
            for cycle in 1...3 {
                enter()
                try? await Task.sleep(for: .seconds(3))
                let videoOK = session.videoReady && session.time > 0.5 && session.audioOutput == "audiounit"
                let beforePause = session.time
                session.togglePause()
                try? await Task.sleep(for: .seconds(1))
                let pauseOK = session.paused && abs(session.time - beforePause) < 0.5
                session.togglePause()
                session.seek(3)
                try? await Task.sleep(for: .seconds(1))
                let seekOK = !session.paused && session.time > beforePause + 2
                passed = passed && videoOK && pauseOK && seekOK
                session.log("SELF_TEST cycle=\(cycle) video=\(videoOK) pause=\(pauseOK) seek=\(seekOK)")
                leave()
                try? await Task.sleep(for: .seconds(1))
            }
            testResult = passed ? "Self-test passed (3 cycles)" : "Self-test failed; inspect logs"
            session.log("SELF_TEST_COMPLETE passed=\(passed)")
        }
        .onDisappear { if presentRequest == nil { session.stop() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, presentRequest == nil { leave() }
        }
    }
}
