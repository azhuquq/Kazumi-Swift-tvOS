import Foundation

/// Resolver-independent input; accepts local files, HTTP(S) MP4 and HLS URLs.
struct TVPlaybackRequest: Sendable, Equatable {
    let url: URL
    var httpHeaders: [String: String] = [:]
    var title: String = "Video"
    var episodeName: String? = nil
    var startPosition: Double? = nil
    var cookie: String? = nil
    var seriesTitle: String? = nil
    var isLive: Bool = false

    /// Canonical transport copy for either MPV presenter; never given to Shadow.
    func preparedForMPV() throws -> TVPlaybackRequest {
        guard ["file", "http", "https"].contains(url.scheme?.lowercased() ?? ""),
              startPosition.map({ $0.isFinite && $0 >= 0 }) ?? true else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        var copy = self
        if let cookie {
            guard !cookie.contains("\r"), !cookie.contains("\n") else { throw CocoaError(.validationMissingMandatoryProperty) }
            copy.httpHeaders = httpHeaders.filter { $0.key.lowercased() != "cookie" }
            copy.httpHeaders["Cookie"] = cookie
        }
        return copy
    }
}
