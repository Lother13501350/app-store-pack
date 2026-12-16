import AVFoundation
import Foundation
import Testing

@testable import PackKit

@MainActor @Suite(.serialized) struct PreviewTests {
    private let pack = FileManager.default.temporaryDirectory.appending(path: "asp-test-\(UUID().uuidString)")
    private var folder: URL { pack.appending(path: "previews") }
    private var out: URL { pack.appending(path: "out") }

    /// A recording that is green, stands still from 2 to 12 s, and is blue from 12 s on.
    private func take(seconds: Int = 20, turned: Bool = false) async throws {
        let take = pack.appending(path: "takes/walk/en-US")
        try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
        let file = take.appending(path: "recording.mov")
        let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 402, AVVideoHeightKey: 874,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
            ])
        if turned { input.transform = CGAffineTransform(rotationAngle: .pi / 2) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let space = try #require(CGColorSpace(name: CGColorSpace.itur_709))
        for number in 0..<seconds * 30 {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 402, 874, kCVPixelFormatType_32BGRA, nil, &made)
            let buffer = try #require(made)
            CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate)
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = try #require(
                CGContext(
                    data: CVPixelBufferGetBaseAddress(buffer), width: 402, height: 874, bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue))
            let late = number >= 12 * 30
            context.setFillColor(CGColor(srgbRed: 0, green: late ? 0 : 0.6, blue: late ? 0.8 : 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 402, height: 874))
            if number < 2 * 30 || late {
                // Something that moves.
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(CGRect(x: number % 60 * 5, y: 0, width: 80, height: 200))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            #expect(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(number), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try Data(
            """
            {"flow":"walk","locale":"en-US","device":{"kind":"device","family":"iphone","model":"iPhone"},
             "recordedAt":"2026-01-01T00:00:00Z","video":"recording.mov","videoSize":\(turned ? "[874,402]" : "[402,874]"),"shots":[],
             "moments":[{"kind":"mark","name":"blue","time":12}]}
            """.utf8
        ).write(to: take.appending(path: "take.json"))
    }

    private func write(_ edit: String, page: String = "", copy: [String: String] = [:]) throws -> Preview {
        try FileManager.default.createDirectory(at: folder.appending(path: "copy"), withIntermediateDirectories: true)
        let file = folder.appending(path: "main.json")
        try Data(edit.utf8).write(to: file)
        try Data(page.utf8).write(to: folder.appending(path: "index.html"))
        try JSONEncoder().encode(copy).write(to: folder.appending(path: "copy/en-US.json"))
        return Preview(edit: file, pack: pack, specs: try AppleSpecs.load())
    }

    private func color(_ file: URL, at seconds: Double, x: Int, y: Int) async throws -> [Int] {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        generator.appliesPreferredTrackTransform = true
        (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (.zero, .zero)
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try #require(
            CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return bytes.prefix(3).map(Int.init)
    }

    private func near(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 12 } }

    @Test func cutsAFilmAppleAccepts() async throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        try await take()
        let preview = try write(
            """
            {"clips":[{"take":"walk","from":"start","to":"change after start+0","pause":4,"caption":"hello"},
                      {"take":"walk","from":"blue","to":"end","hold":1.5}],
             "poster":"blue+1"}
            """,
            page: """
                <style>
                  @keyframes in { from { opacity: 0 } }
                  @keyframes out { to { opacity: 0 } }
                  [data-caption] i { position: absolute; left: 0; top: 0; width: 100%; height: 50%; background: #f00;
                    animation: in 1s linear both, out 1s linear calc(var(--length) - 1s) forwards; }
                  p { position: absolute; left: 40px; top: 40px; font-size: 60px; }
                </style>
                <div data-caption="hello"><i></i><p data-copy="hello"></p></div>
                """, copy: ["hello": "Hello"])
        #expect(try preview.locales() == ["en-US"])
        let result = try await preview.run(locale: "en-US", into: out)
        #expect(result.problems.isEmpty)
        #expect(result.displayClass == "iphone")
        // Two seconds of movement, four of standing still, eight of blue and the frame that stays.
        #expect(abs(result.seconds - 15.5) < 0.05)
        #expect(abs(result.posterSeconds - 7) < 0.05)

        let check = await checkPreview(result.film, specs: try AppleSpecs.load())
        #expect(check.errors.isEmpty, "\(check.errors)")
        #expect(check.facts["size"] == "886×1920")

        // The caption comes, stays and goes at the film's pace, over the app's own colour.
        let recording = pack.appending(path: "takes/walk/en-US/recording.mov")
        let green = try await color(recording, at: 3, x: 200, y: 600)
        let half = [128, green[1] / 2, green[2] / 2]
        #expect(near(try await color(result.film, at: 0, x: 500, y: 800), green))
        #expect(near(try await color(result.film, at: 0.5, x: 500, y: 800), half))
        #expect(near(try await color(result.film, at: 3, x: 500, y: 800), [255, 0, 0]))
        #expect(near(try await color(result.film, at: 5.5, x: 500, y: 800), half))
        #expect(near(try await color(result.film, at: 3, x: 500, y: 1200), green))
        #expect(
            near(
                try await color(result.film, at: 8, x: 500, y: 800), try await color(recording, at: 14, x: 200, y: 600))
        )
        for name in ["poster-main.png", "main-overview.png"] {
            #expect(FileManager.default.fileExists(atPath: out.appending(path: name).path))
        }
    }

    @Test func aRecordingOnItsSideIsTurned() async throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        try await take(seconds: 16, turned: true)
        let film = try await write(#"{"clips":[{"take":"walk"}]}"#).run(locale: "en-US", into: out).film
        #expect(await checkPreview(film, specs: try AppleSpecs.load()).facts["size"] == "1920×886")
        // The white square at the bottom of the stored frames is at the left of the turned ones, as a player shows it.
        let recording = pack.appending(path: "takes/walk/en-US/recording.mov")
        for (x, y) in [(60, 60), (420, 200), (820, 300), (60, 350)] {
            let shown = try await color(film, at: 1, x: x * 1920 / 874, y: y * 886 / 402)
            #expect(near(shown, try await color(recording, at: 1, x: x, y: y)), "at \(x), \(y)")
        }
    }

    @Test func saysWhatIsWrongBeforeDrawingAnything() async throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        try await take(seconds: 14)
        let short = try write(#"{"clips":[{"take":"walk","to":"2"}]}"#)
        await #expect(throws: PackError("2.0 s long in en-US; App Previews are 15 to 30 s. The clips last 2.0 s")) {
            _ = try await short.run(locale: "en-US", into: out)
        }
        await #expect(throws: PackError.self) { _ = try await short.run(locale: "ja", into: out) }
        let unnamed = try write(#"{"clips":[{"take":"walk","hold":3,"caption":"nothing"}]}"#)
        await #expect(throws: PackError("the page has no element with data-caption=\"nothing\"")) {
            _ = try await unnamed.run(locale: "en-US", into: out)
        }
        let quick = try write(
            #"{"clips":[{"take":"walk","hold":3},{"take":"walk","to":"0.5","caption":"a"}]}"#,
            page: #"<div data-caption="a"><p data-copy="a" style="font-size:60px"></p></div>"#,
            copy: ["a": "Far too much to read"])
        #expect(try await quick.run(locale: "en-US", into: out).problems.map(\.part) == ["a"])
    }

    @Test func soundsPlayWhereTheirMomentIs() throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        try FileManager.default.createDirectory(at: pack, withIntermediateDirectories: true)
        let click = pack.appending(path: "click.caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
        buffer.frameLength = 4410
        for index in 0..<4410 { buffer.floatChannelData![0][index] = 0.5 }
        do { try AVAudioFile(forWriting: click, settings: format.settings).write(from: buffer) }
        let mixed = pack.appending(path: "mixed.caf")
        try Sound.mix([.init(file: click, start: 1, volume: 0.5)], music: nil, seconds: 2, into: mixed)
        let samples = try Sound.read(mixed)
        #expect(
            abs(
                try Sound.mix(
                    [], music: .init(file: click, start: 0, volume: 1), seconds: 2,
                    into: pack.appending(path: "music.caf")) - 1.9) < 0.01)
        #expect(samples[0].count == 96_000)
        for channel in samples {
            #expect(channel[40_000] == 0)
            #expect(abs(channel[50_000] - 0.25) < 0.1)
            #expect(channel[60_000] == 0)
        }
    }
}
