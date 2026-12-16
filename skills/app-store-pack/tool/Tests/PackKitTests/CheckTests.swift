import AVFoundation
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import PackKit

/// A folder that is removed when the test ends.
final class Scratch {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "asp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func file(_ path: String) throws -> URL {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return file
    }
}

func writePNG(_ size: PixelSize, alpha: Bool, to url: URL) throws {
    let info = alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
    let context = try #require(
        CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue))
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: alpha ? 0.5 : 1))
    context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
    let image = try #require(context.makeImage())
    let destination = try #require(
        CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
}

@Suite struct ScreenshotCheckTests {
    let specs: AppleSpecs
    init() throws { specs = try AppleSpecs.load() }

    @Test func acceptsAnOpaquePNGOfTheRightSize() throws {
        let scratch = try Scratch()
        let file = try scratch.file("01.png")
        try writePNG(PixelSize(1206, 2622), alpha: false, to: file)
        let result = checkScreenshot(file, specs: specs)
        #expect(result.errors.isEmpty)
        #expect(result.displayClass == "iphone-6.3")
    }

    @Test func refusesTransparencyAndOddSizes() throws {
        let scratch = try Scratch()
        let file = try scratch.file("01.png")
        try writePNG(PixelSize(1000, 2000), alpha: true, to: file)
        let result = checkScreenshot(file, specs: specs)
        #expect(result.errors.contains { $0.contains("alpha channel") })
        #expect(result.errors.contains { $0.contains("1000×2000") })
    }

    @Test func refusesAFileThatIsNotAnImage() throws {
        let scratch = try Scratch()
        let file = try scratch.file("01.png")
        try Data("hello".utf8).write(to: file)
        #expect(checkScreenshot(file, specs: specs).errors == ["not a readable image"])
    }
}

@Suite struct SetCheckTests {
    let specs: AppleSpecs
    init() throws { specs = try AppleSpecs.load() }

    private func shot(_ path: String, _ id: String) -> CheckResult {
        var result = CheckResult(file: path, kind: "screenshot")
        result.displayClass = id
        return result
    }

    @Test func aSetWithoutTheRequiredSizeFails() {
        let sets = checkSets([shot("en-US/01.png", "iphone-6.9")], specs: specs)
        #expect(sets.count == 1)
        #expect(sets[0].errors.first?.contains("iphone-6.3") == true)
    }

    @Test func iPadIsOnlyRequiredWhenThereAreIPadScreens() {
        let phone = checkSets([shot("en-US/01.png", "iphone-6.3")], specs: specs)
        #expect(phone[0].passed)
        let tablet = checkSets([shot("en-US/01.png", "iphone-6.3"), shot("en-US/02.png", "ipad-11")], specs: specs)
        #expect(tablet[0].errors.first?.contains("ipad-13") == true)
    }

    @Test func elevenScreenshotsAreTooMany() {
        let shots = (1...11).map { shot("en-US/\($0).png", "iphone-6.3") }
        #expect(checkSets(shots, specs: specs)[0].errors.first?.contains("maximum is 10") == true)
    }
}

@Suite struct TextCheckTests {
    let specs: AppleSpecs
    init() throws { specs = try AppleSpecs.load() }

    private func limit(_ key: String) throws -> AppleSpecs.TextLimit {
        try #require(specs.text.first { $0.key == key })
    }

    @Test func countsCharactersNotBytes() throws {
        let name = try limit("name")
        #expect(checkText(String(repeating: "帳", count: 30) + "\n", limit: name).passed)
        #expect(!checkText(String(repeating: "帳", count: 31), limit: name).passed)
    }

    @Test func keywordsWarnAtOneHundredBytes() throws {
        let result = checkText(String(repeating: "帳", count: 40), limit: try limit("keywords"))
        #expect(result.passed)
        #expect(result.warnings.count == 1)
    }
}

@Suite struct PreviewCheckTests {
    let specs: AppleSpecs
    init() throws { specs = try AppleSpecs.load() }

    @Test func readsTheProfileAndLevel() {
        let high40 = H264Profile(avcC: Data([1, 100, 0, 40, 0xFF]))
        #expect(high40?.profile == 100)
        #expect(high40?.level == 40)
        #expect(H264Profile(avcC: Data([0, 1])) == nil)
    }

    @Test func aShortSilentOddVideoFailsOnEachCount() async throws {
        let scratch = try Scratch()
        let file = try scratch.file("preview.mp4")
        try await writeVideo(PixelSize(640, 480), seconds: 2, fps: 30, to: file)
        let errors = await checkPreview(file, specs: specs).errors
        #expect(errors.contains { $0.contains("15 to 30 s") })
        #expect(errors.contains { $0.contains("640×480") })
        #expect(errors.contains { $0.contains("no audio track") })
    }
}

/// A plain H.264 file with no sound, for the checks to refuse.
func writeVideo(_ size: PixelSize, seconds: Int, fps: Int32, to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
    writer.add(input)
    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    let pool = try #require(adaptor.pixelBufferPool)
    for frame in 0..<seconds * Int(fps) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        adaptor.append(try #require(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
    }
    input.markAsFinished()
    await writer.finishWriting()
    #expect(writer.status == .completed)
}
