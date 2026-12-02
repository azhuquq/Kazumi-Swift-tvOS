import Foundation

/// Resolver-independent input; accepts local files, HTTP(S) MP4 and HLS URLs.
struct TVPlaybackRequest: Sendable {
    let url: URL
    var httpHeaders: [String: String] = [:]
    var title: String = "Video"
    var episodeName: String? = nil
    var startPosition: Double? = nil
}
