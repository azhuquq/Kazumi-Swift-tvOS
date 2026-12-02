// Original deterministic test media; uses only Apple's system frameworks.
import AVFoundation
import CoreText

let output = URL(fileURLWithPath: CommandLine.arguments[1])
guard !FileManager.default.fileExists(atPath: output.path) else { fatalError("Refusing to overwrite existing media") }
let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1280, AVVideoHeightKey: 720,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_000_000, AVVideoMaxKeyFrameIntervalKey: 30]
])
let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
    kCVPixelBufferWidthKey as String: 1280, kCVPixelBufferHeightKey as String: 720,
    kCVPixelBufferCGImageCompatibilityKey as String: true,
    kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
])
let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
    AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000
])
writer.add(video); writer.add(audio)
guard writer.startWriting() else { fatalError("\(String(describing: writer.error))") }
writer.startSession(atSourceTime: .zero)
var description: CMAudioFormatDescription?
var format = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
    mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
    mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
    mBitsPerChannel: 16, mReserved: 0)
precondition(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &format,
    layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
    extensions: nil, formatDescriptionOut: &description) == noErr)
func ready(_ input: AVAssetWriterInput) {
    while !input.isReadyForMoreMediaData {
        guard writer.status == .writing else { fatalError("\(String(describing: writer.error))") }
        Thread.sleep(forTimeInterval: 0.002)
    }
}
let group = DispatchGroup()
group.enter()
DispatchQueue(label: "fixture.audio").async {
    var audioPosition = 0
    let target = 576000
    while audioPosition < target {
        ready(audio)
        let count = min(1024, target - audioPosition)
        let samples: [Int16] = (0..<count).map { index in
            let t = Double(audioPosition + index) / 48000
            let frequency = Int(t) % 2 == 0 ? 440.0 : 880.0
            let envelope = min(1, min(t.truncatingRemainder(dividingBy: 1) * 30, (1 - t.truncatingRemainder(dividingBy: 1)) * 30))
            return Int16(sin(2 * .pi * frequency * t) * 6500 * envelope)
        }
        var block: CMBlockBuffer?
        precondition(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil,
            blockLength: count * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: count * 2, flags: 0, blockBufferOut: &block) == noErr)
        samples.withUnsafeBytes { bytes in
            precondition(CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: count * 2) == noErr)
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
            presentationTimeStamp: CMTime(value: Int64(audioPosition), timescale: 48000), decodeTimeStamp: .invalid)
        var sampleSize = 2
        var sample: CMSampleBuffer?
        precondition(CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: description,
            sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &sample) == noErr)
        precondition(audio.append(sample!)); audioPosition += count
    }
    audio.markAsFinished()
    group.leave()
}
for frame in 0..<360 {
    ready(video)
    var buffer: CVPixelBuffer?
    precondition(CVPixelBufferPoolCreatePixelBuffer(nil, pixels.pixelBufferPool!, &buffer) == kCVReturnSuccess)
    let pixel = buffer!
    CVPixelBufferLockBaseAddress(pixel, [])
    let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: 1280, height: 720,
        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
    let colors: [CGColor] = [CGColor(red: 1, green: 0, blue: 0, alpha: 1),
        CGColor(red: 0, green: 1, blue: 0, alpha: 1), CGColor(red: 0, green: 0, blue: 1, alpha: 1),
        CGColor(red: 1, green: 1, blue: 0, alpha: 1)]
    for (i, color) in colors.enumerated() {
        context.setFillColor(color); context.fill(CGRect(x: i * 320, y: 0, width: 320, height: 720))
    }
    context.setFillColor(CGColor(gray: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 270, width: 1280, height: 180))
    let text = String(format: "Kazumi TV  %05.2fs  frame %03d", Double(frame) / 30, frame)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Menlo" as CFString, 48, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
    ]))
    context.textPosition = CGPoint(x: 35, y: 350); CTLineDraw(line, context)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: (frame * 8) % 1200, y: 80, width: 80, height: 80))
    CVPixelBufferUnlockBaseAddress(pixel, [])
    precondition(pixels.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))

}
video.markAsFinished(); group.wait()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }; done.wait()
guard writer.status == .completed else { fatalError("\(String(describing: writer.error))") }
print("Generated original 12s 1280x720 30fps H.264 + mono AAC 48kHz, alternating 440/880Hz: \(output.path)")
