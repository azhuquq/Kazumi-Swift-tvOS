import Foundation
import Libmpv
import SwiftUI

/// Independent tvOS application. The original diagnostic remains available in player tools.
@main
struct MPVProbeApp: App {
    var body: some Scene {
        WindowGroup {
            KazumiTVRoot()
        }
    }
}

private struct ProbeResult: Codable {
    let passed: Bool
    let clientAPIVersion: String
    let mpvVersion: String?
    let detail: String
}

@MainActor
private enum MPVCoreProbe {
    static func run() -> ProbeResult {
        let api = mpv_client_api_version()
        let apiVersion = "\(api >> 16).\(api & 0xffff)"

        guard let handle = mpv_create() else {
            return ProbeResult(
                passed: false, clientAPIVersion: apiVersion, mpvVersion: nil,
                detail: "mpv_create returned nil"
            )
        }

        var initialized = false
        defer {
            if initialized {
                mpv_terminate_destroy(handle)
            } else {
                mpv_destroy(handle)
            }
        }

        for (name, value) in [("config", "no"), ("terminal", "no"), ("vo", "null"), ("ao", "null")] {
            let status = mpv_set_option_string(handle, name, value)
            guard status >= 0 else {
                return ProbeResult(
                    passed: false, clientAPIVersion: apiVersion, mpvVersion: nil,
                    detail: "\(name)=\(value): \(String(cString: mpv_error_string(status))) (\(status))"
                )
            }
        }

        let status = mpv_initialize(handle)
        guard status >= 0 else {
            return ProbeResult(
                passed: false, clientAPIVersion: apiVersion, mpvVersion: nil,
                detail: "mpv_initialize: \(String(cString: mpv_error_string(status))) (\(status))"
            )
        }
        initialized = true

        var version: String?
        if let rawVersion = mpv_get_property_string(handle, "mpv-version") {
            version = String(cString: rawVersion)
            mpv_free(rawVersion)
        }
        return ProbeResult(
            passed: true, clientAPIVersion: apiVersion, mpvVersion: version,
            detail: "Core initialized and destroyed with vo=null, ao=null. Playback is not tested."
        )
    }
}

struct ProbeView: View {
    @State private var result: ProbeResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Kazumi TV · MPVKit Probe")
                .font(.largeTitle)
            if let result {
                Text(result.passed ? "Core initialization passed" : "Core initialization failed")
                    .font(.title2)
                Text("Client API: \(result.clientAPIVersion)")
                Text("MPV: \(result.mpvVersion ?? "unavailable")")
                Text(result.detail)
            } else {
                Text("Checking MPVKit…")
            }
        }
        .padding(80)
        .task {
            guard result == nil else { return }
            let measured = MPVCoreProbe.run()
            result = measured
            if let data = try? JSONEncoder().encode(measured),
               let json = String(data: data, encoding: .utf8) {
                FileHandle.standardOutput.write(Data("MPV_PROBE_RESULT \(json)\n".utf8))
            }
        }
    }
}
