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
    ///
    /// - Parameter say: told when reading failed and is tried again
    public static func cut(
        _ source: URL, from start: Double, to end: Double, into output: URL, say: (String) -> Void = { _ in }
    ) async throws -> PixelSize {
        // Half a file must not look like a take.
        let part = output.deletingPathExtension().appendingPathExtension("part.mov")
        defer { try? FileManager.default.removeItem(at: part) }
        let size: PixelSize
        do {
            size = try await write(source, from: start, to: end, into: part)
        } catch let unreadable as Unreadable {
            // The system's decoder can give up on a file it reads well the next time, and the take was good.
            say("\(unreadable.message); trying once more")
            do {
                size = try await write(source, from: start, to: end, into: part)
            } catch let unreadable as Unreadable { throw PackError(unreadable.message + ", twice") }
        }
        try? FileManager.default.removeItem(at: output)
        try FileManager.default.moveItem(at: part, to: output)
        return size
    }

    private struct Unreadable: Error {
        var message: String
        init(_ error: (any Error)?) { message = "cannot read the recording: \(explain(error))" }
    }

    private static func write(_ source: URL, from start: Double, to end: Double, into output: URL) async throws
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
        guard reader.startReading() else { throw Unreadable(reader.error) }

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
            // Going on would fill the rest of the recording with the last frame that could be read.
            guard reader.status != .failed else { throw Unreadable(reader.error) }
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
        reader.cancelReading()
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw PackError("the recording was not written: \(explain(writer.error))")
        }
        return PixelSize(Int(abs(shownSize.width).rounded()), Int(abs(shownSize.height).rounded()))
    }
}

/// A system error with the codes that tell it apart from others with the same words.
func explain(_ error: (any Error)?) -> String {
    guard let error = error as NSError? else { return "unknown error" }
    let cause = (error.userInfo[NSUnderlyingErrorKey] as? NSError).map { ", \($0.domain) \($0.code)" } ?? ""
    return "\(error.localizedDescription) (\(error.domain) \(error.code)\(cause))"
}
