import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import PackKit

/// Small pages at a small size: what is tested is the same at any.
@MainActor @Suite(.serialized) struct RenderTests {
    private let pack = FileManager.default.temporaryDirectory.appending(path: "asp-test-\(UUID().uuidString)")
    private let size = PixelSize(300, 600)
    private var page: URL { pack.appending(path: "screenshots/index.html") }
    private var out: URL { pack.appending(path: "out/set") }

    private func write(_ html: String, copy: [String: String]) throws {
        let folder = pack.appending(path: "screenshots/copy")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(html.utf8).write(to: page)
        try JSONEncoder().encode(copy).write(to: folder.appending(path: "en-US.json"))
    }

    /// A screen of the app: red on the left, blue on the right.
    private func screen() throws {
        let folder = pack.appending(path: "takes/flow/en-US/shots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = try #require(
            CGContext(
                data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 50, height: 100))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 50, y: 0, width: 50, height: 100))
        let file = folder.appending(path: "home.png") as CFURL
        let target = try #require(CGImageDestinationCreateWithURL(file, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(target))
    }

    private func color(of file: URL, x: Int, y: Int) throws -> [Int] {
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try #require(
            CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(
            image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return bytes.prefix(3).map(Int.init)
    }

    private func near(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 12 } }

    @Test func drawsEveryShotWithTheAppsOwnScreen() async throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        try screen()
        try write(
            """
            <section data-shot="first" style="background:#0f0"><h1 data-copy="title" style="font-size:20px"></h1>
            <img data-take="flow/home" data-crop="50 0 50 100" style="position:absolute;left:100px;top:300px;width:100px"></section>
            <section data-shot="second" style="background:#ff0"></section>
            """, copy: ["title": "Hello"])
        let result = try await Render(page: page, pack: pack).run(locale: "en-US", size: size, into: out)
        #expect(result.files.map(\.lastPathComponent) == ["01-first.png", "02-second.png"])
        #expect(result.problems.isEmpty)
        #expect(FileManager.default.fileExists(atPath: result.overview.path))
        // Only the blue half of the screen was asked for.
        #expect(near(try color(of: result.files[0], x: 110, y: 350), [0, 0, 255]))
        #expect(near(try color(of: result.files[0], x: 10, y: 590), [0, 255, 0]))
        #expect(near(try color(of: result.files[1], x: 10, y: 590), [255, 255, 0]))

        let source = try #require(CGImageSourceCreateWithURL(result.files[0] as CFURL, nil))
        let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect(facts?[kCGImagePropertyPixelWidth] as? Int == 300)
        #expect(facts?[kCGImagePropertyPixelHeight] as? Int == 600)
        #expect(facts?[kCGImagePropertyHasAlpha] as? Bool != true)
    }

    @Test func reportsTextThatCannotBeRead() async throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        try write(
            """
            <section data-shot="one">
              <p data-copy="long" style="position:absolute;top:0;margin:0;font-size:40px;white-space:nowrap"></p>
              <p data-copy="small" style="position:absolute;top:100px;margin:0;font-size:6px"></p>
              <p data-copy="a" style="position:absolute;top:200px;margin:0;font-size:30px"></p>
              <p data-copy="b" style="position:absolute;top:205px;margin:0;font-size:30px"></p>
            </section>
            """, copy: ["long": "Far too long for one line here", "small": "tiny", "a": "under", "b": "over"])
        let problems = try await Render(page: page, pack: pack).run(locale: "en-US", size: size, into: out).problems
        #expect(problems.count == 3)
        #expect(problems.contains { $0.what.contains("\"long\" goes") })
        #expect(problems.contains { $0.what.contains("\"small\" is set at 6 px") })
        #expect(problems.contains { $0.what.contains("\"a\" and \"b\"") })
    }

    @Test func saysWhatIsMissing() async throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        let render = Render(page: page, pack: pack)
        try write("<section data-shot=\"one\"><p data-copy=\"title\"></p></section>", copy: [:])
        await #expect(throws: PackError("copy/en-US.json has no text for title")) {
            _ = try await render.run(locale: "en-US", size: size, into: out)
        }
        try write("<section data-shot=\"one\"><img data-take=\"flow/home\"></section>", copy: [:])
        await #expect(throws: PackError.self) {
            _ = try await render.run(locale: "en-US", size: size, into: out)
        }
        try write("<p>nothing</p>", copy: [:])
        await #expect(throws: PackError("the page has no element with data-shot")) {
            _ = try await render.run(locale: "en-US", size: size, into: out)
        }
    }

    @Test func refusesWhatWouldDrawWrongly() async throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        let render = Render(page: page, pack: pack)
        try write(
            "<p style=\"height:50px\">above</p><section data-shot=\"one\" style=\"height:80vh\"></section>", copy: [:])
        await #expect(throws: PackError.self) {
            _ = try await render.run(locale: "en-US", size: size, into: out)
        }
        // A wrapper is fine as long as each shot can be brought into the frame.
        try write(
            """
            <main><section data-shot="one" style="background:#f00"></section>
            <section data-shot="two" style="background:#00f"></section></main>
            """, copy: [:])
        let files = try await render.run(locale: "en-US", size: size, into: out).files
        #expect(near(try color(of: files[0], x: 10, y: 300), [255, 0, 0]))
        #expect(near(try color(of: files[1], x: 10, y: 300), [0, 0, 255]))

        try write(
            """
            <style>@font-face { font-family: Nowhere; src: url(nowhere.woff2); }</style>
            <section data-shot="one"><h1 data-copy="title" style="font-family:Nowhere"></h1></section>
            """, copy: ["title": "Hello"])
        await #expect(throws: PackError("the page uses files that cannot be read: the font Nowhere")) {
            _ = try await render.run(locale: "en-US", size: size, into: out)
        }
    }

    @Test func findsTheLanguages() throws {
        defer { try? FileManager.default.removeItem(at: pack) }
        try write("", copy: [:])
        #expect(try Render.locales(beside: page) == ["en-US"])
    }
}
