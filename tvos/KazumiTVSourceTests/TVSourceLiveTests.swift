import XCTest
import UIKit
@testable import KazumiTVMPVProbe

/// Opt-in network audit of the actually installed rules, never a catalog install.
/// A resolved URL alone is PARTIAL; PASS requires an actual MPV frame and clock advance.
@MainActor
final class TVSourceLiveTests: XCTestCase {
    func testInstalledSources() async throws {
        guard ProcessInfo.processInfo.environment["KAZUMI_SOURCE_AUDIT"] == "1" else {
            throw XCTSkip("Use the KazumiTVSourceAudit scheme to opt into live requests")
        }
        let store = TVRulesStore()
        XCTAssertEqual(store.plugins.count, 17, "Audit the installed 17 rules; do not silently substitute seed rules")
        try await audit(store.plugins, outputName: "b34-source-matrix.json")
    }

    func testVerifiedPlaybackSources() async throws {
        guard ProcessInfo.processInfo.environment["KAZUMI_SOURCE_AUDIT"] == "1" else { throw XCTSkip("Live audit is opt-in") }
        let plugins = TVRulesStore().plugins.filter { ["giriGiriLove", "MXdm"].contains($0.name) }
        XCTAssertEqual(plugins.count, 2)
        try await audit(plugins, outputName: "b34-verified-regression.json")
    }

    func testAGEFirstRoute() async throws {
        guard ProcessInfo.processInfo.environment["KAZUMI_SOURCE_AUDIT"] == "1" else { throw XCTSkip("Live audit is opt-in") }
        let plugin = try XCTUnwrap(TVRulesStore().plugins.first { $0.name == "AGE" && $0.version == "1.6" })
        let engine = RuleEngine(requestExecutor: TVRuleExecutor(stage: "b35-age"))
        let search = try await engine.search(RuleExecutionConfig(plugin: plugin), keyword: "学生会也有洞")
        let match = try XCTUnwrap(search.response.data.first)
        let chapters = try await engine.queryChapters(RuleExecutionConfig(plugin: plugin), source: match.src)
        let raw = try XCTUnwrap(chapters.roads.first?.data.first)
        print("B35_AGE search=PASS episodes=PASS version=\(plugin.version) routes=\(chapters.roads.count)")
        do {
            let request = try await TVSourceResolver().resolve(plugin: plugin, raw: raw, title: match.name, episode: "01")
            print("B35_AGE media=PASS host=\(request.url.host ?? "unknown")")
            let played = try await play(request)
            print("B35_AGE mpv=\(played ? "PASS" : "FAIL")")
            XCTAssertTrue(played)
        } catch {
            print("B35_AGE failure=" + TVRuleFailure.describe(error))
            throw error
        }
    }

    func testPriorityProviders() async throws {
        guard ProcessInfo.processInfo.environment["KAZUMI_SOURCE_AUDIT"] == "1" else { throw XCTSkip("Live audit is opt-in") }
        try await audit(TVRulesStore().plugins.filter { ["sorani", "xfdmnext"].contains($0.name) }, outputName: "b35-priority-matrix.json")
    }

    private func audit(_ plugins: [Plugin], outputName: String) async throws {
        var rows: [[String: String]] = []
        for plugin in plugins {
            var row = ["name": plugin.name, "version": plugin.version, "search": "NOT TESTED",
                       "episodes": "NOT TESTED", "media": "NOT TESTED", "transport": "NOT TESTED",
                       "mpv": "NOT TESTED", "overall": "FAIL"]
            var matches: [SearchItem] = []
            for query in ["学生会也有洞", "脑洞学生会", "葬送的芙莉莲"] {
                do {
                    let result = try await RuleEngine(requestExecutor: TVRuleExecutor(stage: "audit-search"))
                        .search(RuleExecutionConfig(plugin: plugin), keyword: query)
                    matches = result.response.data
                    if !matches.isEmpty { row["query"] = query; break }
                } catch {
                    row["reason"] = TVRuleFailure.describe(error)
                    if case RuleError.noResult = error { continue }
                    break
                }
            }
            do {
                guard let match = matches.first else { throw TVMediaError.mediaMissing }
                row["search"] = "PASS"; row["matchedTitle"] = match.name
                row["overall"] = "PARTIAL"; row["reason"] = nil
                let trace = try await RuleEngine(requestExecutor: TVRuleExecutor(stage: "audit-episodes"))
                    .queryChapters(RuleExecutionConfig(plugin: plugin), source: match.src)
                row["episodes"] = "PASS"
                row["episodeCount"] = String(trace.roads.reduce(0) { $0 + $1.data.count })
                var attempts: [String] = []
                for road in trace.roads.prefix(4) {
                    guard let raw = road.data.first else { continue }
                    do {
                        let request = try await TVSourceResolver().resolve(plugin: plugin, raw: raw, title: match.name, episode: "01")
                        row["media"] = "PASS"; row["mediaHost"] = request.url.host ?? "local"
                        row["transport"] = "PARTIAL"
                        let result = try await play(request)
                        row["mpv"] = result ? "PASS" : "FAIL"
                        attempts.append("\(road.name): media=PASS mpv=\(result ? "PASS" : "FAIL")")
                        if result {
                            row["transport"] = "PASS"; row["overall"] = "PASS"
                            row["route"] = road.name; row["reason"] = nil; break
                        }
                        row["reason"] = "MPV open failed or no frame/clock advance within 20 seconds"
                    } catch {
                        attempts.append("\(road.name): " + TVRuleFailure.describe(error))
                        if row["media"] != "PASS" { row["media"] = "FAIL" }
                        row["reason"] = TVRuleFailure.describe(error)
                        if case TVJavaScriptError.rateLimited = error { break }
                    }
                }
                row["attempts"] = attempts.joined(separator: " | ")

            } catch {
                if row["search"] != "PASS" { row["search"] = "FAIL" }
                else if row["episodes"] != "PASS" { row["episodes"] = "FAIL" }
                else { row["media"] = "FAIL" }
                if row["reason"] == nil { row["reason"] = TVRuleFailure.describe(error) }
            }
            rows.append(row)
            let json = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
            print("B34_SOURCE " + String(decoding: json, as: UTF8.self))
        }
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        let file = URL.documentsDirectory.appendingPathComponent(outputName)
        try data.write(to: file, options: .atomic)
        print("B34_AUDIT completed sources=\(rows.count) mpvPass=\(rows.filter { $0["mpv"] == "PASS" }.count)")
    }

    private func play(_ request: TVPlaybackRequest) async throws -> Bool {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: \.isKeyWindow) else { throw XCTSkip("No visible test-host window for Metal") }
        let core = TVMPVPlaybackController()
        let view = PlaybackMetalView(frame: window.bounds)
        core.prepare(try request.preparedForMPV())
        view.onReady = { [weak core] layer in core?.attach(layer) }
        window.addSubview(view)
        view.layoutIfNeeded()
        defer { view.onReady = nil; core.stop(reason: "B34.audit.cleanup"); view.removeFromSuperview() }
        var firstTime: Double?
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(200))
            let state = core.bridgeState
            if state.ready, !state.paused, !state.buffering {
                if let firstTime, state.time - firstTime > 0.6 {
                    print("B34_MPV frame=true vo=\(core.videoOutput) ao=\(core.audioOutput) time=\(state.time) duration=\(state.duration)")
                    return true
                }
                if firstTime == nil { firstTime = state.time }
            }
            if state.error != nil { return false }
        }
        return false
    }
}
