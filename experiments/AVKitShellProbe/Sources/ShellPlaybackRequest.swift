import Foundation

/// B3 input boundary. Only mediaRequest is handed to MPV; no network data reaches Shadow.
struct ShellPlaybackRequest: Sendable {
    var mediaRequest: TVPlaybackRequest
    var seriesTitle: String?
    var isLive = false

    init(request: TVPlaybackRequest, cookie: String? = nil, seriesTitle: String? = nil, isLive: Bool? = nil) throws {
        var input = request
        input.cookie = cookie ?? request.cookie
        mediaRequest = try input.preparedForMPV()
        self.seriesTitle = seriesTitle ?? request.seriesTitle
        self.isLive = isLive ?? request.isLive
    }
}
