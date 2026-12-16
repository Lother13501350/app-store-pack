import Foundation
import Testing

@testable import PackKit

@Suite struct SpecTests {
    let specs: AppleSpecs
    init() throws { specs = try AppleSpecs.load() }

    @Test func requiredSizes() {
        let required = specs.screenshots.classes.filter { $0.required == true }.map(\.id)
        #expect(required == ["iphone-6.3", "ipad-13"])
    }

    @Test func landscapeIsPortraitRotatedUnlessAppleSaysOtherwise() throws {
        let large = try #require(specs.screenshotClass("iphone-6.9"))
        #expect(large.accepts(PixelSize(2868, 1320)))
        let small = try #require(specs.screenshotClass("iphone-4.0"))
        #expect(small.accepts(PixelSize(1136, 600)))
        #expect(!small.accepts(PixelSize(1096, 640)))
    }

    @Test func everyModernIPhoneSharesOnePreviewSize() {
        #expect(specs.previewClasses(accepting: PixelSize(886, 1920)).map(\.id) == ["iphone"])
        #expect(specs.previewClasses(accepting: PixelSize(1920, 886)).map(\.id) == ["iphone"])
        #expect(specs.previewClasses(accepting: PixelSize(1206, 2622)).isEmpty)
    }

    @Test func pixelSizeReadsAndWritesAsAPair() throws {
        let data = try JSONEncoder().encode(PixelSize(886, 1920))
        #expect(String(decoding: data, as: UTF8.self) == "[886,1920]")
        #expect(try JSONDecoder().decode(PixelSize.self, from: data) == PixelSize(886, 1920))
    }
}

@Suite struct SpecWatchTests {
    let specs: AppleSpecs
    init() throws { specs = try AppleSpecs.load() }

    private func page(_ sizes: [PixelSize], phrases: String) -> String {
        "<main><p>\(phrases)</p>" + sizes.map { "<td>\($0.width) x \($0.height) pixels</td>" }.joined() + "</main>"
    }

    @Test func anUnchangedPageHasNoDrift() {
        let html = page(
            specs.screenshots.classes.flatMap(\.allSizes),
            phrases: "alpha channels iPhone with Dynamic Island (medium display)")
        #expect(SpecWatch.screenshotDrift(html: html, specs: specs).isEmpty)
    }

    @Test func newAndGoneSizesAreReported() {
        var sizes = specs.screenshots.classes.flatMap(\.allSizes)
        sizes.removeAll { $0 == PixelSize(1320, 2868) }
        sizes.append(PixelSize(1400, 3000))
        let html = page(sizes, phrases: "alpha channels iPhone with Dynamic Island (medium display)")
        let drift = SpecWatch.screenshotDrift(html: html, specs: specs)
        #expect(drift.added == [PixelSize(1400, 3000)])
        #expect(drift.removed == [PixelSize(1320, 2868)])
    }

    @Test func aMissingRuleIsReported() {
        let html = page(specs.screenshots.classes.flatMap(\.allSizes), phrases: "alpha channels")
        #expect(SpecWatch.screenshotDrift(html: html, specs: specs).missingPhrases.count == 1)
    }

    @Test func multiplicationSignsCount() {
        #expect(
            SpecWatch.sizes(in: "1398 × 2034 pixels, 750 x 1334 pixels") == [
                PixelSize(1398, 2034), PixelSize(750, 1334),
            ])
    }
}

@Suite struct ArgumentsTests {
    @Test func readsOptionsFlagsAndWords() throws {
        let a = try Arguments(
            ["run", "--out", "x", "--size=1320x2868", "--json", "flow.json"], options: ["out", "size"], flags: ["json"])
        #expect(a.positional == ["run", "flow.json"])
        #expect(a["out"] == "x")
        #expect(a["size"] == "1320x2868")
        #expect(a.has("json"))
    }

    @Test func refusesWhatItDoesNotKnow() {
        #expect(throws: PackError("unknown option --nope")) { try Arguments(["--nope"]) }
        #expect(throws: PackError("--out needs a value")) { try Arguments(["--out"], options: ["out"]) }
    }
}
