import AVFoundation
import Foundation

/// Works on the recording XCTest makes on the device.
public enum Recording {
    /// App Previews are 30 frames a second at most, and XCTest records about as many.
    public static let frameRate: Int32 = 30

    /// Writes the part between two moments as a new file with evenly spaced frames.
    ///
    /// The source starts on the home screen, which can show private things, so the frames outside the range must not
    /// stay in the file, as they would in a cut without encoding. It also only holds a frame where the screen
    /// changed, which editing tools read wrongly.
    public static func cut(_ source: URL, from start: Double, to end: Double, into output: URL) async throws
        -> PixelSize
    {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw PackError("the recording has no picture")
        }
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let pixels = PixelSize(Int(size.width), Int(size.height))
        let shownSize = size.applying(transform)
        guard end > start else { throw PackError("the recording is empty") }

        let reader = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ])
        reader.add(frames)
        guard reader.startReading() else { throw PackError("cannot read the recording: \(explain(reader.error))") }

        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: pixels.width, AVVideoHeightKey: pixels.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 30_000_000, AVVideoExpectedSourceFrameRateKey: frameRate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ])
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw PackError("cannot write the recording: \(explain(writer.error))") }
        writer.startSession(atSourceTime: .zero)

        var shown: CVPixelBuffer?
        var next = frames.copyNextSampleBuffer()
        for tick in 0..<max(1, Int(((end - start) * Double(frameRate)).rounded())) {
            let time = start + Double(tick) / Double(frameRate)
            while let sample = next, shown == nil || CMSampleBufferGetPresentationTimeStamp(sample).seconds <= time {
                if let image = CMSampleBufferGetImageBuffer(sample) { shown = image }
                next = frames.copyNextSampleBuffer()
            }
            guard let shown else { throw PackError("the recording has no frames") }
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else {
                    throw PackError("the recording was not written: \(explain(writer.error))")
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            guard adaptor.append(shown, withPresentationTime: CMTime(value: CMTimeValue(tick), timescale: frameRate))
            else { throw PackError("the recording was not written: \(explain(writer.error))") }
        }
        guard reader.status != .failed else { throw PackError("cannot read the recording: \(explain(reader.error))") }
        reader.cancelReading()
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw PackError("the recording was not written: \(explain(writer.error))")
        }
        return PixelSize(Int(abs(shownSize.width).rounded()), Int(abs(shownSize.height).rounded()))
    }

    private static func explain(_ error: (any Error)?) -> String { error?.localizedDescription ?? "unknown error" }
}
