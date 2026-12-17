import CoreGraphics
import Foundation

/// Turns a page designed for one app into its App Store screenshots.
///
/// The page is ordinary HTML whose `data-shot` elements each fill one screenshot. They are laid out in a row, as on
/// the App Store, so something may run from one into the next. What changes between languages stays out of the page:
/// - `data-copy="key"` takes its text from `copy/<locale>.json` beside the page
/// - `<img data-take="flow/shot">` takes the app's own screen in that language, and `data-crop="x y width height"`,
///   in the screen's pixels, a part of it
@MainActor
public final class Render {
    public struct Result: Sendable {
        public var files: [URL]
        public var overview: URL
        public var problems: [PageProblem]
    }

    private let page: URL
    private let pack: URL

    /// - Parameters:
    ///   - page: the HTML file
    ///   - pack: the folder that holds `takes`; the page can read what is in it and nothing else on disk
    public init(page: URL, pack: URL) {
        self.page = page
        self.pack = pack
    }

    /// The languages there is text for.
    public static func locales(beside page: URL) throws -> [String] {
        try Page.locales(beside: page)
    }

    public func run(locale: String, size: PixelSize, into folder: URL) async throws -> Result {
        let drawn = Page(page, pack: pack, size: size, part: "data-shot")
        let shots = try await drawn.open(
            locale: locale,
            style: """
                body { display: flex; width: max-content; }
                [data-shot] { flex: none; position: relative; width: 100vw; height: 100vh; box-sizing: border-box; }
                """)
        guard !shots.isEmpty else { throw PackError("the page has no element with data-shot") }
        if let bad = shots.first(where: { $0.isEmpty || $0.contains("/") }) {
            throw PackError("data-shot=\"\(bad)\" cannot be a file name")
        }
        var problems: [PageProblem] = []
        for index in shots.indices { problems += try await drawn.problems(of: index) }

        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        var images: [CGImage] = []
        for (index, name) in shots.enumerated() {
            let image = try await picture(of: drawn, at: index, size: size)
            let file = folder.appending(path: String(format: "%02d-%@.png", index + 1, name))
            try write(image, to: file)
            files.append(file)
            images.append(image)
        }
        let overview = folder.deletingLastPathComponent().appending(path: "\(folder.lastPathComponent)-overview.png")
        try write(try row(of: images), to: overview)
        return Result(files: files, overview: overview, problems: problems)
    }

    // MARK: - Pictures

    private func picture(of page: Page, at index: Int, size: PixelSize) async throws -> CGImage {
        let inPlace = try await page.run(
            """
            const shot = document.querySelectorAll("[data-shot]")[index];
            const before = shot.getBoundingClientRect();
            window.scrollBy(before.left, before.top);
            await new Promise(r => setTimeout(r, 60));
            const now = shot.getBoundingClientRect();
            return [now.left, now.top, now.width - innerWidth, now.height - innerHeight].every(d => Math.abs(d) < 1);
            """, ["index": index])
        guard inPlace as? Bool == true else {
            throw PackError("screenshot \(index + 1) does not fill its frame; put data-shot elements directly in body")
        }
        // On a Mac with a Retina display this holds twice the pixels, so it is drawn down to the size Apple wants.
        let full = try await page.snapshot()
        let canvas = try PackKit.canvas(size.width, size.height)
        canvas.draw(full, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        guard let result = canvas.makeImage() else { throw PackError("the page was not drawn") }
        return result
    }
}
