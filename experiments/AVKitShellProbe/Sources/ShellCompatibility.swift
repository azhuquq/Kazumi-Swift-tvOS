import Foundation

// Value-only compatibility for PlaybackMVP.swift. The original struct is in TVPlayerView.swift;
// do not import that screen or its SwiftUI application dependencies into this experiment.
struct TVMediaTrack: Equatable {
    let rawID: Int
    let type: String
    let title: String
    let language: String
    let selected: Bool
}

// This experiment accepts bundled files only. Keep the shared controller's diagnostic boundary
// without importing TVRuleDiagnostics.swift and its rule/network service dependencies.
enum TVTrace {
    static func redact(_ text: String) -> String {
        if text.range(of: #"(?i)(cookie|authorization|ticket|token|password)\s*[:=]"#,
                      options: .regularExpression) != nil { return "[sensitive diagnostic redacted]" }
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s<>\"']+"#) else { return "[diagnostic]" }
        let redacted = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                      withTemplate: "[network URL redacted]")
        return String(redacted.prefix(700))
    }
}
