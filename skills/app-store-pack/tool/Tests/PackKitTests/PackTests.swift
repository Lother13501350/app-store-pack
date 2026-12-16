import Foundation
import Testing

@testable import PackKit

@Suite struct PackTests {
    let specs: AppleSpecs
    let scratch: Scratch
    var target: URL { scratch.url.appending(path: "AppStorePack/pack") }

    init() throws {
        specs = try AppleSpecs.load()
        scratch = try Scratch()
    }

    private func shot(_ path: String, _ size: PixelSize) throws {
        try writePNG(size, alpha: false, to: try scratch.file("AppStorePack/out/\(path)"))
    }

    private func text(_ path: String, _ text: String) throws {
        try Data(text.utf8).write(to: try scratch.file(path))
    }

    private func set(_ locale: String) throws {
        try shot("\(locale)/screenshots/iphone-6.9/01-home.png", PixelSize(1320, 2868))
        try shot("\(locale)/screenshots/iphone-6.3/01-home.png", PixelSize(1206, 2622))
        try shot("\(locale)/screenshots/iphone-6.3-overview.png", PixelSize(900, 400))
    }

    private func build(text: String? = nil) async throws -> Pack.Result {
        try await Pack(
            scratch.url.appending(path: "AppStorePack"), text: text.map { scratch.url.appending(path: $0) },
            specs: specs
        ).build(into: target)
    }

    private func files() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: target.path).filter { $0.contains(".") }.sorted()
    }

    @Test func laysFilesOutAsFastlaneReadsThem() async throws {
        try set("en-US")
        try text("metadata/en-US/name.txt", "Crumb & <Co>\n")
        try text("metadata/en-US/support_url.txt", "https://example.com")
        try text("metadata/review_information/phone_number.txt", "private")
        let result = try await build(text: "metadata")
        #expect(result.checks.allSatisfy { $0.passed })
        let found = try files()
        #expect(
            found == [
                ".app-store-pack", "UPLOAD.md", "index.html", "metadata/en-US/name.txt",
                "metadata/en-US/support_url.txt", "screenshots/en-US/iphone-6.3_01-home.png",
                "screenshots/en-US/iphone-6.9_01-home.png",
            ])
        let page = try String(contentsOf: target.appending(path: "index.html"), encoding: .utf8)
        #expect(page.contains("Crumb &amp; &lt;Co>"))
        #expect(page.contains("12 of 30"))
    }

    @Test func saysWhatIsMissingOrOutOfDate() async throws {
        try set("en-US")
        try set("pt")
        try text("metadata/fr-FR/name.txt", "Miette")
        try text("metadata/default/name.txt", "Crumb")
        try text("AppStorePack/screenshots/copy/en-US.json", "{}")
        try FileManager.default.setAttributes(
            [.modificationDate: Date.now.addingTimeInterval(60)],
            ofItemAtPath: scratch.url.appending(path: "AppStorePack/screenshots/copy/en-US.json").path)
        try Data().write(to: try scratch.file("AppStorePack/out/en-US/previews/old.mp4"))
        let notes = try await build(text: "metadata").notes
        #expect(notes.contains { $0.hasPrefix("en-US: the iphone-6.3 screenshots are older") })
        #expect(notes.contains { $0.hasPrefix("en-US: old.mp4 was left out") })
        #expect(notes.contains { $0.hasPrefix("pt was left out") && $0.hasSuffix("it has pt-BR, pt-PT") })
        #expect(notes.contains { $0.hasPrefix("default was left out") && $0.hasSuffix("language") })
        #expect(notes.contains { $0.hasPrefix("fr-FR has no screenshots") })
    }

    @Test func replacesOnlyAPack() async throws {
        try set("en-US")
        _ = try await build()
        try shot("en-US/screenshots/iphone-6.9/02-more.png", PixelSize(1320, 2868))
        _ = try await build()
        var found = try files()
        #expect(found.contains("screenshots/en-US/iphone-6.9_02-more.png"))

        try FileManager.default.removeItem(at: target)
        try text("AppStorePack/pack/holiday.txt", "mine")
        await #expect(throws: PackError.self) { _ = try await build() }
        found = try files()
        #expect(found == ["holiday.txt"])
    }

    @Test func needsSomethingToPack() async throws {
        try text("metadata/en-US/name.txt", "Crumb")
        await #expect(throws: PackError.self) { _ = try await build(text: "metadata") }
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func leavesAFileAlone() async throws {
        try set("en-US")
        try text("AppStorePack/pack", "mine")
        await #expect(throws: PackError.self) { _ = try await build() }
        let kept = try String(contentsOf: target, encoding: .utf8)
        #expect(kept == "mine")
    }

    @Test func namesItsOwnPlaceForFastlane() async throws {
        try set("en-US")
        let source = scratch.url.appending(path: "AppStorePack")
        let other = scratch.url.appending(path: "build/store")
        _ = try await Pack(source, text: nil, specs: specs).build(into: other)
        let steps = try String(contentsOf: other.appending(path: "UPLOAD.md"), encoding: .utf8)
        #expect(steps.contains("screenshots_path: \"build/store/screenshots\""))
        #expect(!steps.contains("app_previews_path"))
    }
}
