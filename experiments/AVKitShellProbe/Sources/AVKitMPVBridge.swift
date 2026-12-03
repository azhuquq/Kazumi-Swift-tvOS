import AVFoundation
import Foundation

/// B1 experiment. MPV is authoritative; AVPlayer contains only the local black composition.
/// All mutations are serialized on MainActor. No suppression timers infer user intent.
@MainActor
@objcMembers
public final class AVKitMPVBridge: NSObject {
    private let shadow: AVPlayer
    private let mpv: ShellMPVAdapter
    @nonobjc var onState: ((TVMPVBridgeState, String?) -> Void)?
    @nonobjc var allowsSeeking = false
    private var bridgeError: String?
    private var seekDeadline: TimeInterval?
    private var lastCorrection = -Double.infinity
    private var observations: [NSKeyValueObservation] = []
    private var timer: Timer?
    private var active = true
    private var mutationDepth = 0
    private var loadGeneration = 1
    private var seekGeneration = 0
    private var shadowSeekGeneration = 0
    private var shadowSeekInFlight = false
    private var pendingSeekTime: Double?
    private var shouldResumePlaybackAfterSeek = false
    private var previous: TVMPVBridgeState?
    private var ticks = 0
    private var commandCount = 0
    private var suppressedCount = 0
    private var checks: Task<Void, Never>?
    private var navigationResume: (generation: Int, paused: Bool)?
    private var awaitingNativeResume: (from: Double, target: Double, generation: Int)?

    public init(shadow: AVPlayer, mpv: ShellMPVAdapter) {
        self.shadow = shadow
        self.mpv = mpv
        super.init()
        observations.append(shadow.observe(\.rate, options: [.old, .new]) { [weak self] _, change in
            // KVO's synchronous delivery preserves the source mutation context. Do not
            // enqueue it and later guess whether the originating operation was ours.
            guard Thread.isMainThread else {
                NSLog("B1 LIMITATION rate KVO off-main; origin cannot safely be inferred")
                return
            }
            MainActor.assumeIsolated {
                self?.rateChanged(old: change.oldValue ?? 0, new: change.newValue ?? 0)
            }
        })
        observations.append(shadow.observe(\.defaultRate, options: [.new]) { [weak self] player, _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                guard let self, self.active, self.mutationDepth == 0 else { return }
                self.changeSpeed(Double(player.defaultRate), source: "native-defaultRate")
            }
        })
        observations.append(shadow.observe(\.timeControlStatus, options: [.new]) { player, _ in
            NSLog("B1 SHADOW timeControlStatus=%ld (diagnostic, not play intent)", player.timeControlStatus.rawValue)
        })
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.synchronize() }
        }
        NSLog("B1 BRIDGE created; observations=3 timer=1; MPV authoritative")
    }

    private func programMutation(_ operation: () -> Void) {
        mutationDepth += 1
        defer { mutationDepth -= 1 }
        operation()
    }

    private func rateChanged(old: Float, new: Float) {
        guard active, old != new else { return }
        if mutationDepth > 0 {
            suppressedCount += 1
            NSLog("B1 RATE source=bridge old=%.2f new=%.2f suppressed=%d", old, new, suppressedCount)
            return
        }
        let state = mpv.state
        if new > 0, let resume = navigationResume, resume.generation == seekGeneration {
            navigationResume = nil
            if resume.paused {
                // The public AVKit will-resume delegate identifies this rate change
                // as navigation completion, rather than guessing from elapsed time.
                programMutation { shadow.pause() }
                NSLog("B1 RATE source=native-navigation-resume suppressed generation=%d; preserving MPV pause=%d",
                      resume.generation, state.paused)
                return
            }
        }
        // A local timeline ending is not a user Pause. This is an exact media-time
        // boundary, not a wall-clock suppression window. Let MPV reach its own EOF.
        if new == 0, let item = shadow.currentItem,
           item.duration.isNumeric, CMTimeCompare(shadow.currentTime(), item.duration) >= 0 {
            NSLog("B1 RATE source=shadow-end ignored; mpv=%.3f eof=%d", state.time, state.eof)
            return
        }
        NSLog("B1 RATE source=external old=%.2f new=%.2f mpvTime=%.3f mpvPause=%d pending=%@",
              old, new, state.time, state.paused, pendingSeekTime.map(String.init(describing:)) ?? "none")
        guard state.ready else { return }
        // Nonzero trick-play rates are not represented as MPV playback speeds in B1.
        // Seek commits are forwarded exclusively through AVKit's public seek delegate.
        guard new == 0 || (0.5...2).contains(new) else {
            NSLog("B1 LIMITATION unbridged native trick-play rate=%.2f", new)
            return
        }
        // rate=0/nonzero expresses Pause/Play; AVKit documents defaultRate
        // as the selected speed. A resume at 1 must not reset MPV speed.
        let paused = new == 0
        if pendingSeekTime != nil { shouldResumePlaybackAfterSeek = !paused }
        do {
            if !paused && state.eof { _ = nativeSeek(to: 0) }
            if paused != state.paused || (!paused && state.eof) {
                try mpv.setPaused(paused)
                commandCount += 1
                NSLog("B1 COMMAND native-%@ count=%d", paused ? "pause" : "play", commandCount)
            }
        } catch { NSLog("B1 ERROR native rate: %@", String(describing: error)) }
    }

    /// Called only by AVPlayerViewController's public native navigation delegate.
    public func nativeSeek(to seconds: Double) -> Double {
        let state = mpv.state
        guard active, allowsSeeking, state.seekable, state.ready, seconds.isFinite else { return state.time }
        let target = min(max(0, seconds), state.duration)
        seekGeneration += 1
        navigationResume = nil
        pendingSeekTime = target
        seekDeadline = ProcessInfo.processInfo.systemUptime + 8
        bridgeError = nil
        shouldResumePlaybackAfterSeek = !state.paused && !state.eof
        // Invalidate any older correction before committing the newer MPV target.
        shadowSeekGeneration += 1
        programMutation { shadow.currentItem?.cancelPendingSeeks() }
        shadowSeekInFlight = false
        do {
            try mpv.seekAbsolute(target)
            try mpv.setPaused(!shouldResumePlaybackAfterSeek)
            commandCount += 1
            NSLog("B1 SEEK request generation=%d target=%.3f resume=%d mpvBefore=%.3f",
                  seekGeneration, target, shouldResumePlaybackAfterSeek, state.time)
        } catch {
            pendingSeekTime = nil
            recoverSeek("MPV rejected seek")
            return mpv.state.time
        }
        return target
    }

    public func nativeNavigation(from seconds: Double, to target: Double) -> Double {
        let result = nativeSeek(to: target)
        awaitingNativeResume = (seconds, result, seekGeneration)
        return result
    }

    public func nativeWillResume(from seconds: Double, to target: Double) {
        guard active else { return }
        // Simulator also delivered navigation via willResume without timeToSeek.
        // Deduplicate the paired delegates by their media-time identity, never a
        // delay window; an unpaired willResume must still reach MPV.
        let paired = awaitingNativeResume.map {
            $0.generation == seekGeneration && abs($0.from - seconds) < 0.001 && abs($0.target - target) < 0.001
        } ?? false
        awaitingNativeResume = nil
        if !paired { _ = nativeSeek(to: target) }
        guard shadow.rate == 0 else { return }
        navigationResume = (seekGeneration, !shouldResumePlaybackAfterSeek)
        NSLog("B1 NAVIGATION resume transaction generation=%d preservePause=%d",
              seekGeneration, !shouldResumePlaybackAfterSeek)
    }

    public func setPlaybackRate(_ value: Double) { changeSpeed(value, source: "MPV-menu") }

    private func changeSpeed(_ value: Double, source: String) {
        guard active, value.isFinite, (0.5...2).contains(value) else { return }
        let transaction = UUID().uuidString
        NSLog("B33 SPEED begin transaction=%@ source=%@ requested=%.2f shadowRate=%.2f defaultRate=%.2f mpv=%.2f",
              transaction, source, value, shadow.rate, shadow.defaultRate, mpv.state.rate)
        do {
            if abs(mpv.state.rate - value) > 0.001 { try mpv.setRate(value) }
            let actual = mpv.state.rate
            let confirmed = abs(actual - value) < 0.001
            bridgeError = confirmed ? nil : "MPV speed readback mismatch"
            if confirmed { programMutation { shadow.defaultRate = Float(actual) } }
            NSLog("B33 SPEED end transaction=%@ result=%@ readback=%.2f pause=%d",
                  transaction, confirmed ? "confirmed" : "failed", actual, mpv.state.paused)
        } catch {
            bridgeError = "MPV speed change failed"
            programMutation { shadow.defaultRate = Float(mpv.state.rate) }
            NSLog("B33 SPEED end transaction=%@ result=command-failed", transaction)
        }
    }

    @nonobjc func synchronizeNativeUI(_ action: () -> Void) { programMutation(action) }

    public func clearControlError() { bridgeError = nil }

    public func installTimeline(_ item: AVPlayerItem?) {
        loadGeneration += 1
        shadowSeekGeneration += 1
        shadowSeekInFlight = false
        programMutation { shadow.pause(); shadow.replaceCurrentItem(with: item) }
        if item != nil { correctClock(to: mpv.state.time) }
    }

    private func recoverSeek(_ reason: String) {
        pendingSeekTime = nil
        seekDeadline = nil
        navigationResume = nil
        awaitingNativeResume = nil
        bridgeError = reason
        try? mpv.setPaused(!shouldResumePlaybackAfterSeek)
        correctClock(to: mpv.state.time)
        NSLog("B2 SEEK recovery generation=%d reason=%@", seekGeneration, reason)
    }

    private func correctClock(to seconds: Double) {
        guard !shadowSeekInFlight else { return }
        shadowSeekInFlight = true
        lastCorrection = ProcessInfo.processInfo.systemUptime
        shadowSeekGeneration += 1
        let generation = shadowSeekGeneration
        let load = loadGeneration
        NSLog("B1 CLOCK correction generation=%d target=%.3f", generation, seconds)
        programMutation {
            shadow.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                Task { @MainActor [weak self] in
                    guard let self, self.active, self.loadGeneration == load,
                          self.shadowSeekGeneration == generation else { return }
                    self.shadowSeekInFlight = false
                    NSLog("B1 CLOCK completion generation=%d finished=%d", generation, finished)
                }
            }
        }
    }

    private func synchronize() {
        guard active else { return }
        let state = mpv.state
        onState?(state, bridgeError ?? state.error)
        guard state.ready, state.error == nil else {
            programMutation { shadow.pause() }
            return
        }
        guard shadow.currentItem?.status == .readyToPlay else { return }
        defer { previous = state }
        if let target = pendingSeekTime {
            // A command returning is not proof of a completed MPV seek. Acknowledge
            // only actual MPV time-pos and seeking readback for the latest target.
            if !state.seeking && abs(state.time - target) < 0.25 {
                NSLog("B1 SEEK acknowledged generation=%d target=%.3f mpv=%.3f paused=%d",
                      seekGeneration, target, state.time, state.paused)
                pendingSeekTime = nil
                correctClock(to: state.time)
            } else {
                programMutation { shadow.pause() }
                if let deadline = seekDeadline, ProcessInfo.processInfo.systemUptime > deadline { recoverSeek("Seek acknowledgement timed out") }
                return
            }
        }
        let moving = !state.paused && !state.buffering && !state.seeking && !state.eof
        let desiredRate: Float = moving ? Float(state.rate) : 0
        let shadowAtEnd = shadow.currentItem.map {
            $0.duration.isNumeric && CMTimeCompare(shadow.currentTime(), $0.duration) >= 0
        } ?? false
        if abs(Double(shadow.defaultRate) - state.rate) > 0.001 {
            programMutation { shadow.defaultRate = Float(state.rate) }
        }
        if shadow.rate != desiredRate, !(moving && shadowAtEnd) {
            programMutation { shadow.rate = desiredRate }
        }
        let shadowTime = shadow.currentTime().seconds
        let difference = shadowTime - state.time
        // Leave paused AVKit previews alone until they commit through the delegate.
        // A real external MPV seek or EOF still updates the paused Shadow position.
        let mpvMovedWhilePaused = previous.map { abs($0.time - state.time) > 0.3 } ?? true
        if difference.isFinite, abs(difference) > 0.35, ProcessInfo.processInfo.systemUptime - lastCorrection >= 2,
           !state.seeking, moving || mpvMovedWhilePaused || (state.eof && previous?.eof != true) {
            correctClock(to: state.eof ? state.duration : state.time)
        }
        ticks += 1
        if ticks % 10 == 0 {
            NSLog("B1 STATE mpv=%.3f shadow=%.3f drift=%.3f duration=%.3f pause=%d seeking=%d buffering=%d eof=%d rate=%.2f mpvSpeed=%.2f uptime=%.3f commands=%d suppressed=%d",
                  state.time, shadowTime, difference, state.duration, state.paused,
                  state.seeking, state.buffering, state.eof, shadow.rate, state.rate, ProcessInfo.processInfo.systemUptime, commandCount, suppressedCount)
        }
    }

    public func invalidate() {
        guard active else { return }
        active = false
        loadGeneration += 1
        shadowSeekGeneration += 1
        pendingSeekTime = nil
        navigationResume = nil
        awaitingNativeResume = nil
        onState = nil
        checks?.cancel(); checks = nil
        timer?.invalidate(); timer = nil
        observations.forEach { $0.invalidate() }; observations.removeAll()
        programMutation { shadow.currentItem?.cancelPendingSeeks(); shadow.pause() }
        NSLog("B1 CLEANUP observations=0 timer=0 pending=0 commands=%d suppressed=%d", commandCount, suppressedCount)
    }

    deinit { NSLog("B1 BRIDGE deinit") }

    /// Small opt-in integration check, not UI automation. Native Remote runs are
    /// recorded separately. Uses actual libmpv readback for every assertion.
    public func runChecks() {
        guard checks == nil else { return }
        checks = Task { @MainActor [weak self] in
            guard let self else { return }
            @MainActor func wait(_ predicate: @MainActor () -> Bool) async -> Bool {
                for _ in 0..<80 {
                    if Task.isCancelled || !self.active { return false }
                    if predicate() { return true }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                return false
            }
            @MainActor func report(_ name: String, _ passed: Bool) {
                let s = self.mpv.state
                NSLog("B1 CHECK %@ %@ mpv=%.3f pause=%d eof=%d shadow=%.3f rate=%.2f commands=%d",
                      name, passed ? "PASS" : "FAIL", s.time, s.paused, s.eof,
                      self.shadow.currentTime().seconds, self.shadow.rate, self.commandCount)
            }
            guard await wait({ self.mpv.state.ready && self.shadow.rate == 1 }) else {
                report("ready", false); return
            }
            // Public AVPlayer mutations simulate the observed native rate changes.
            self.shadow.pause()
            report("external-shadow-pause", await wait({ self.mpv.state.paused }))
            self.shadow.play()
            report("external-shadow-play", await wait({ !self.mpv.state.paused }))
            let before = self.commandCount
            try? self.mpv.setPaused(true)
            report("mpv-pause-no-feedback", await wait({ self.shadow.rate == 0 && self.commandCount == before }))
            try? self.mpv.seekAbsolute(2)
            report("mpv-seek-two", await wait({ !self.mpv.state.seeking && abs(self.mpv.state.time - 2) < 0.1 && abs(self.shadow.currentTime().seconds - 2) < 0.15 }))
            _ = self.nativeSeek(to: 8)
            report("delegate-path-two-to-eight-paused", await wait({ self.pendingSeekTime == nil && abs(self.mpv.state.time - 8) < 0.1 && self.mpv.state.paused && abs(self.shadow.currentTime().seconds - 8) < 0.15 }))
            _ = self.nativeSeek(to: 3)
            _ = self.nativeSeek(to: 6)
            _ = self.nativeSeek(to: 4.5)
            report("rapid-seek-latest-wins-paused", await wait({ self.pendingSeekTime == nil && abs(self.mpv.state.time - 4.5) < 0.1 && self.mpv.state.paused && abs(self.shadow.currentTime().seconds - 4.5) < 0.15 }))
            let commands = self.commandCount
            try? self.mpv.setPaused(false)
            report("mpv-resume-no-feedback", await wait({ self.shadow.rate == 1 && self.commandCount == commands }))
            try? self.mpv.seekAbsolute(10)
            report("mpv-eof", await wait({ self.mpv.state.eof && self.shadow.rate == 0 }))
            try? self.mpv.seekAbsolute(2)
            try? self.mpv.setPaused(true)
            report("prepared-native-scrub-at-two", await wait({ !self.mpv.state.eof && abs(self.mpv.state.time - 2) < 0.1 && self.mpv.state.paused && abs(self.shadow.currentTime().seconds - 2) < 0.15 }))
            NSLog("B1 CHECK sequence finished; waiting for real Remote scrub and Back")
        }
    }
}
