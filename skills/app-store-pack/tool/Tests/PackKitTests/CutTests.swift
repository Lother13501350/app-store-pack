import AVFoundation
import Foundation
import Testing

@testable import PackKit

@Suite(.serialized) struct CutTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "asp-test-\(UUID().uuidString)")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// A film of one grey that gets lighter, with uneven frames, as a screen recording has.
    private func film(at times: [Double], transform: CGAffineTransform = .identity) async throws -> URL {
        let file = folder.appending(path: "source.mov")
        let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 640,
            ])
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for (number, time) in times.enumerated() {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 640, kCVPixelFormatType_32BGRA, nil, &buffer)
            let frame = try #require(buffer)
            CVPixelBufferLockBaseAddress(frame, [])
            memset(
                CVPixelBufferGetBaseAddress(frame), Int32(40 + 20 * number),
                CVPixelBufferGetBytesPerRow(frame) * 640)
            CVPixelBufferUnlockBaseAddress(frame, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            #expect(adaptor.append(frame, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return file
    }

    /// When each frame shows, and how light it is.
    private func frames(of file: URL) async throws -> [(time: Double, light: Int)] {
        let asset = AVURLAsset(url: file)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        #expect(reader.startReading())
        var all: [(Double, Int)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(image, .readOnly)
            let light = try #require(CVPixelBufferGetBaseAddress(image)).load(as: UInt8.self)
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
            all.append((CMSampleBufferGetPresentationTimeStamp(sample).seconds, Int(light)))
        }
        return all
    }

    @Test func cutsToEvenFramesFromTheGivenMoment() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // 40 until 0.5 s, then 60, then 80 from 1.5 s, then 100 from 2.5 s.
        let source = try await film(at: [0, 0.5, 1.5, 2.5])
        let output = folder.appending(path: "recording.mov")
        let size = try await Recording.cut(source, from: 1, to: 2, into: output)
        #expect(size == PixelSize(320, 640))

        let frames = try await frames(of: output)
        #expect(frames.count == 30)
        for (number, frame) in frames.enumerated() { #expect(abs(frame.time - Double(number) / 30) < 0.001) }
        // Nothing from before the cut, and the change lands half a second in.
        #expect(abs(frames[0].light - 60) < 6)
        #expect(abs(frames[14].light - 60) < 6)
        #expect(abs(frames[16].light - 80) < 6)
        #expect(abs(frames[29].light - 80) < 6)
    }

    @Test func keepsARecordingTheRightWayUp() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let turned = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 640, ty: 0)
        let source = try await film(at: [0, 0.5, 1], transform: turned)
        let output = folder.appending(path: "recording.mov")
        #expect(try await Recording.cut(source, from: 0, to: 1, into: output) == PixelSize(640, 320))
        let track = try #require(try await AVURLAsset(url: output).loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.preferredTransform) == turned)
    }

    @Test func leavesNothingBehindWhenTheSourceIsDamaged() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await film(at: (0..<60).map { Double($0) / 30 })
        // The index at the end stays whole; the pictures before it do not.
        var bytes = try Data(contentsOf: source)
        let pictures = try #require(bytes.range(of: Data("mdat".utf8)))
        let index = try #require(bytes.range(of: Data("moov".utf8), options: .backwards))
        for place in (pictures.upperBound + 8)..<(index.lowerBound - 4) { bytes[place] = 0xFF }
        try bytes.write(to: source)

        let output = folder.appending(path: "recording.mov")
        var said: [String] = []
        await #expect(throws: PackError.self) {
            _ = try await Recording.cut(source, from: 0, to: 2, into: output) { said.append($0) }
        }
        #expect(said.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["source.mov"])
    }
}
