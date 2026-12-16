import AppKit
import UniformTypeIdentifiers
import WebKit

/// Turns a page designed for one app into its App Store screenshots.
///
/// The page is ordinary HTML whose `data-shot` elements each fill one screenshot. They are laid out in a row, as on
/// the App Store, so something may run from one into the next. What changes between languages stays out of the page:
/// - `data-copy="key"` takes its text from `copy/<locale>.json` beside the page
/// - `<img data-take="flow/shot">` takes the app's own screen in that language, and `data-crop="x y width height"`,
///   in the screen's pixels, a part of it
@MainActor
public final class Render {
    /// Text that a reader could not read, and where.
    public struct Problem: Equatable, Sendable, CustomStringConvertible {
        public var shot: String
        public var what: String
        public var description: String { "\(shot): \(what)" }
    }

    public struct Result: Sendable {
        public var files: [URL]
        public var overview: URL
        public var problems: [Problem]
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
        let folder = page.deletingLastPathComponent().appending(path: "copy")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let locales = files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
        guard !locales.isEmpty else {
            throw PackError("there is no text to set: put one file per language in \(folder.path), such as en-US.json")
        }
        return locales
    }

    public func run(locale: String, size: PixelSize, into folder: URL) async throws -> Result {
        let copyFile = page.deletingLastPathComponent().appending(path: "copy/\(locale).json")
        guard let data = try? Data(contentsOf: copyFile) else { throw PackError("there is no \(copyFile.path)") }
        guard let copy = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw PackError("\(copyFile.lastPathComponent) must be one JSON object of keys and texts")
        }

        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        let loading = Loading()
        view.navigationDelegate = loading
        try await loading.load(page, in: view, reading: pack)

        let shots = try await prepare(view, locale: locale, copy: copy)
        let problems = try await measure(view)

        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        var images: [CGImage] = []
        for (index, name) in shots.enumerated() {
            let image = try await picture(of: view, at: index, size: size)
            let file = folder.appending(path: String(format: "%02d-%@.png", index + 1, name))
            try write(image, to: file)
            files.append(file)
            images.append(image)
        }
        let overview = folder.deletingLastPathComponent().appending(path: "\(folder.lastPathComponent)-overview.png")
        try write(try Self.row(of: images), to: overview)
        return Result(files: files, overview: overview, problems: problems)
    }

    // MARK: - The page

    /// Fills in the text and the app's screens, and waits until everything is there to be drawn.
    private func prepare(_ view: WKWebView, locale: String, copy: [String: String]) async throws -> [String] {
        let wanted = try await view.callAsyncJavaScript(
            """
            const shots = [...document.querySelectorAll("[data-shot]")];
            return {
              shots: shots.map(s => s.dataset.shot),
              copy: [...document.querySelectorAll("[data-copy]")].map(e => e.dataset.copy),
              takes: [...document.querySelectorAll("img[data-take]")].map(e => [e.dataset.take, e.dataset.crop ?? ""]),
            };
            """, contentWorld: .page)
        guard let wanted = wanted as? [String: Any], let shots = wanted["shots"] as? [String],
            let keys = wanted["copy"] as? [String], let takes = wanted["takes"] as? [[String]]
        else { throw PackError("the page could not be read") }
        guard !shots.isEmpty else { throw PackError("the page has no element with data-shot") }
        guard Set(shots).count == shots.count else { throw PackError("two elements have the same data-shot") }
        if let bad = shots.first(where: { $0.isEmpty || $0.contains("/") }) {
            throw PackError("data-shot=\"\(bad)\" cannot be a file name")
        }
        let missing = Set(keys).subtracting(copy.keys).sorted()
        guard missing.isEmpty else {
            throw PackError("copy/\(locale).json has no text for \(missing.joined(separator: ", "))")
        }
        let pictures = try takes.map { try screen($0[0], crop: $0[1], locale: locale) }

        let broken = try await view.callAsyncJavaScript(
            """
            document.documentElement.lang = locale;
            const style = document.createElement("style");
            style.textContent = `
              html, body { margin: 0; padding: 0; }
              body { display: flex; width: max-content; }
              [data-shot] { flex: none; position: relative; width: 100vw; height: 100vh; box-sizing: border-box; }
              [data-copy] { white-space: pre-line; }
              ::-webkit-scrollbar { display: none; }`;
            document.head.prepend(style);
            for (const e of document.querySelectorAll("[data-copy]")) e.textContent = copy[e.dataset.copy];
            document.querySelectorAll("img[data-take]").forEach((e, i) => { e.src = pictures[i]; });
            const images = [...document.images];
            await Promise.all(images.map(i => i.decode().catch(() => {})));
            // A font is only fetched once text asks for it, which may not have happened yet.
            const missing = [];
            await Promise.all([...document.fonts].map(f => f.load().catch(() => missing.push(`the font ${f.family}`))));
            await document.fonts.ready;
            return images.filter(i => !i.naturalWidth).map(i => i.getAttribute("src")?.slice(0, 120) ?? "an image")
              .concat(missing);
            """, arguments: ["locale": locale, "copy": copy, "pictures": pictures], contentWorld: .page)
        if let broken = broken as? [String], !broken.isEmpty {
            throw PackError("the page uses files that cannot be read: \(broken.joined(separator: ", "))")
        }
        return shots
    }

    /// One of the app's screens as a data URL: a page read from disk may not cut up pictures itself.
    private func screen(_ name: String, crop: String, locale: String) throws -> String {
        let parts = name.split(separator: "/")
        guard parts.count == 2 else { throw PackError("data-take=\"\(name)\" must be a flow and a shot: flow/shot") }
        let file = pack.appending(path: "takes/\(parts[0])/\(locale)/shots/\(parts[1]).png")
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let whole = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw PackError(
                "there is no screen \(name) in \(locale); run asp shoot on the flow \(parts[0]) with --locale \(locale)"
            )
        }
        guard !crop.isEmpty else { return try dataURL(whole) }
        let numbers = crop.split(separator: " ").compactMap { Double($0) }
        guard numbers.count == 4 else { throw PackError("data-crop=\"\(crop)\" must be x, y, width and height") }
        let area = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        guard CGRect(x: 0, y: 0, width: whole.width, height: whole.height).contains(area),
            let part = whole.cropping(to: area)
        else { throw PackError("data-crop=\"\(crop)\" is outside \(name), which is \(whole.width)×\(whole.height)") }
        return try dataURL(part)
    }

    private func dataURL(_ image: CGImage) throws -> String {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw PackError("a screen could not be prepared")
        }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw PackError("a screen could not be prepared") }
        return "data:image/png;base64," + (data as Data).base64EncodedString()
    }

    /// Looks for text that is cut off, on top of other text, or too small for the App Store's thumbnails.
    private func measure(_ view: WKWebView) async throws -> [Problem] {
        let found = try await view.callAsyncJavaScript(
            """
            const problems = [];
            for (const shot of document.querySelectorAll("[data-shot]")) {
              const frame = shot.getBoundingClientRect();
              const texts = [...shot.querySelectorAll("[data-copy]")].filter(e => e.textContent.trim()).map(e => {
                const range = document.createRange();
                range.selectNodeContents(e);
                return { key: e.dataset.copy, e, box: range.getBoundingClientRect() };
              });
              const say = what => problems.push([shot.dataset.shot, what]);
              for (const { key, e, box } of texts) {
                const over = Math.max(frame.left - box.left, box.right - frame.right, frame.top - box.top,
                  box.bottom - frame.bottom);
                if (over > 1) say(`"${key}" goes ${Math.round(over)} px past the edge`);
                const size = parseFloat(getComputedStyle(e).fontSize);
                if (size < Math.min(innerWidth, innerHeight) * 0.029) say(`"${key}" is set at ${Math.round(size)} px, too small to read in the store`);
              }
              texts.forEach((a, i) => texts.slice(i + 1).forEach(b => {
                const x = Math.min(a.box.right, b.box.right) - Math.max(a.box.left, b.box.left);
                const y = Math.min(a.box.bottom, b.box.bottom) - Math.max(a.box.top, b.box.top);
                const line = Math.min(parseFloat(getComputedStyle(a.e).fontSize), parseFloat(getComputedStyle(b.e).fontSize));
                if (x > 1 && y > line * 0.35 && !a.e.contains(b.e) && !b.e.contains(a.e)) {
                  say(`"${a.key}" and "${b.key}" are on top of each other`);
                }
              }));
            }
            return problems;
            """, contentWorld: .page)
        return (found as? [[String]] ?? []).map { Problem(shot: $0[0], what: $0[1]) }
    }

    // MARK: - Pictures

    private func picture(of view: WKWebView, at index: Int, size: PixelSize) async throws -> CGImage {
        let inPlace = try await view.callAsyncJavaScript(
            """
            const shot = document.querySelectorAll("[data-shot]")[index];
            const before = shot.getBoundingClientRect();
            window.scrollBy(before.left, before.top);
            await new Promise(r => setTimeout(r, 60));
            const now = shot.getBoundingClientRect();
            return [now.left, now.top, now.width - innerWidth, now.height - innerHeight].every(d => Math.abs(d) < 1);
            """, arguments: ["index": index], contentWorld: .page)
        guard inPlace as? Bool == true else {
            throw PackError("screenshot \(index + 1) does not fill its frame; put data-shot elements directly in body")
        }
        let settings = WKSnapshotConfiguration()
        settings.rect = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        settings.afterScreenUpdates = true
        let image = try await view.takeSnapshot(configuration: settings)
        // On a Mac with a Retina display this holds twice the pixels, so it is drawn down to the size Apple wants.
        guard let full = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw PackError("the page was not drawn")
        }
        let canvas = try Self.canvas(size.width, size.height)
        canvas.draw(full, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        guard let result = canvas.makeImage() else { throw PackError("the page was not drawn") }
        return result
    }

    /// Opaque sRGB: App Store Connect refuses an alpha channel.
    private static func canvas(_ width: Int, _ height: Int) throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw PackError("not enough memory for a picture of \(width)×\(height)") }
        context.interpolationQuality = .high
        return context
    }

    /// The set side by side, about as the App Store shows it.
    private static func row(of images: [CGImage]) throws -> CGImage {
        let height = 900
        let gap = 24
        let widths = images.map { $0.width * height / $0.height }
        let context = try canvas(widths.reduce(gap) { $0 + $1 + gap }, height + gap * 2)
        context.setFillColor(CGColor(gray: 0.93, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        var x = gap
        for (image, width) in zip(images, widths) {
            let frame = CGRect(x: x, y: gap, width: width, height: height)
            context.saveGState()
            context.addPath(CGPath(roundedRect: frame, cornerWidth: 34, cornerHeight: 34, transform: nil))
            context.clip()
            context.draw(image, in: frame)
            context.restoreGState()
            x += width + gap
        }
        guard let image = context.makeImage() else { throw PackError("the overview was not drawn") }
        return image
    }

    private func write(_ image: CGImage, to file: URL) throws {
        guard
            let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw PackError("cannot write \(file.path)") }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw PackError("cannot write \(file.path)") }
    }
}

@MainActor
private final class Loading: NSObject, WKNavigationDelegate {
    private var waiting: CheckedContinuation<Void, any Error>?

    func load(_ page: URL, in view: WKWebView, reading folder: URL) async throws {
        guard FileManager.default.fileExists(atPath: page.path) else { throw PackError("there is no \(page.path)") }
        try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            view.loadFileURL(page, allowingReadAccessTo: folder)
        }
    }

    private func finish(_ error: (any Error)? = nil) {
        if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
        waiting = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(error) }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) { finish(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(PackError("the page used too much memory"))
    }
}
