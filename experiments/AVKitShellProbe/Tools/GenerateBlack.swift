// Original silent black fixture. No downloads or third-party tools.
import AVFoundation
import CoreVideo

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
precondition(!FileManager.default.fileExists(atPath: destination.path), "Will not overwrite media")
let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 72
])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
    sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                                kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 72])
writer.add(input)
precondition(writer.startWriting())
writer.startSession(atSourceTime: .zero)
for frame in 0..<300 {
    while !input.isReadyForMoreMediaData {
        precondition(writer.status == .writing, "\(String(describing: writer.error))")
        Thread.sleep(forTimeInterval: 0.002)
    }
    var pixel: CVPixelBuffer?
    precondition(CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pixel) == kCVReturnSuccess)
    CVPixelBufferLockBaseAddress(pixel!, [])
    memset(CVPixelBufferGetBaseAddress(pixel!)!, 0, CVPixelBufferGetDataSize(pixel!))
    CVPixelBufferUnlockBaseAddress(pixel!, [])
    precondition(adaptor.append(pixel!, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
}
writer.endSession(atSourceTime: CMTime(seconds: 10, preferredTimescale: 30))
input.markAsFinished()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
precondition(writer.status == .completed, "\(String(describing: writer.error))")
print("Original black H.264 128x72, 30fps, 10s, no audio: \(destination.path)")
