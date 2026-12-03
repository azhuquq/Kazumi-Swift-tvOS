import AVFoundation

/// The only factory for Shadow items. Its input deliberately contains no real media URL/headers.
@MainActor
enum ShadowTimeline {
    static func make(duration: Double, title: String, subtitle: String? = nil) async throws -> AVPlayerItem {
        guard duration.isFinite, duration > 0,
              let url = (Bundle.main.url(forResource: "black", withExtension: "mp4", subdirectory: "Media")
                  ?? Bundle.main.url(forResource: "black", withExtension: "mp4")) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let source = AVURLAsset(url: url)
        let tracks = try await source.loadTracks(withMediaType: .video)
        let clip = try await source.load(.duration)
        guard let video = tracks.first, clip.seconds.isFinite, clip.seconds > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Repeating a short sample then scaling its black frames avoids hundreds of
        // segment inserts for long VOD. There is no audio and no real-media decoding.
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: clip), of: video, at: .zero)
        let target = CMTime(seconds: duration, preferredTimescale: 600)
        composition.scaleTimeRange(CMTimeRange(start: .zero, duration: clip), toDuration: target)
        let item = AVPlayerItem(asset: composition)
        let metadata = AVMutableMetadataItem()
        metadata.identifier = .commonIdentifierTitle
        metadata.value = title as NSString
        metadata.extendedLanguageTag = "und"
        var values: [AVMetadataItem] = [metadata]
        if let subtitle, !subtitle.isEmpty {
            let episode = AVMutableMetadataItem()
            episode.identifier = .iTunesMetadataTrackSubTitle
            episode.value = subtitle as NSString
            episode.extendedLanguageTag = "und"
            values.append(episode)
        }
        item.externalMetadata = values
        NSLog("B33 TITLE metadataCount=%d language=und", values.count)
        NSLog("B2 SHADOW local black only duration=%.3f audioTracks=0", duration)
        return item
    }
}
