import AppKit
import UniformTypeIdentifiers
import WebKit

/// Text in a page that a reader could not read, and where.
public struct PageProblem: Equatable, Sendable, CustomStringConvertible {
    public var part: String
    public var what: String
    public var description: String { "\(part): \(what)" }
}

/// A page designed for one app, opened in one language at one size.
///
/// What changes between languages stays out of the page:
/// - `data-copy="key"` takes its text from `copy/<locale>.json` beside the page
/// - `<img data-take="flow/shot">` takes the app's own screen in that language, and `data-crop="x y width height"`,
///   in the screen's pixels, a part of it
@MainActor
final class Page {
    private let file: URL
    private let pack: URL
    private let part: String
    private let view: WKWebView
    private let loading = Loading()

    /// - Parameters:
    ///   - pack: the folder that holds `takes`; the page can read what is in it and nothing else on disk
    ///   - part: the attribute that names the page's parts, such as `data-shot`
    ///   - clear: leaves what the page doesn't paint see-through
    init(_ file: URL, pack: URL, size: PixelSize, part: String, clear: Bool = false) {
        (self.file, self.pack, self.part) = (file, pack, part)
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        view.navigationDelegate = loading
        if clear { view.setValue(false, forKey: "drawsBackground") }
    }

    /// The languages there is text for.
    static func locales(beside page: URL) throws -> [String] {
        let folder = page.deletingLastPathComponent().appending(path: "copy")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let locales = files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
        guard !locales.isEmpty else {
            throw PackError("there is no text to set: put one file per language in \(folder.path), such as en-US.json")
        }
        return locales
    }

    /// Fills in the text and the app's screens, waits until everything is there to be drawn, and returns the names of
    /// the page's parts.
    func open(locale: String, style: String) async throws -> [String] {
        let copyFile = file.deletingLastPathComponent().appending(path: "copy/\(locale).json")
        guard let data = try? Data(contentsOf: copyFile) else { throw PackError("there is no \(copyFile.path)") }
        guard let copy = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw PackError("\(copyFile.lastPathComponent) must be one JSON object of keys and texts")
        }
        try await loading.load(file, in: view, reading: pack)

        let wanted = try await run(
            """
            return {
              parts: [...document.querySelectorAll(`[${part}]`)].map(e => e.getAttribute(part)),
              copy: [...document.querySelectorAll("[data-copy]")].map(e => e.dataset.copy),
              takes: [...document.querySelectorAll("img[data-take]")].map(e => [e.dataset.take, e.dataset.crop ?? ""]),
            };
            """, ["part": part])
        guard let wanted = wanted as? [String: Any], let parts = wanted["parts"] as? [String],
            let keys = wanted["copy"] as? [String], let takes = wanted["takes"] as? [[String]]
        else { throw PackError("the page could not be read") }
        guard Set(parts).count == parts.count else { throw PackError("two elements have the same \(part)") }
        let missing = Set(keys).subtracting(copy.keys).sorted()
        guard missing.isEmpty else {
            throw PackError("copy/\(locale).json has no text for \(missing.joined(separator: ", "))")
        }
        let pictures = try takes.map { try screen($0[0], crop: $0[1], locale: locale) }

        let broken = try await run(
            """
            document.documentElement.lang = locale;
            const style = document.createElement("style");
            style.textContent = `
              html, body { margin: 0; padding: 0; }
              ${layout}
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
            """, ["locale": locale, "copy": copy, "pictures": pictures, "layout": style])
        if let broken = broken as? [String], !broken.isEmpty {
            throw PackError("the page uses files that cannot be read: \(broken.joined(separator: ", "))")
        }
        return parts
    }

    @discardableResult
    func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript(script, arguments: arguments, contentWorld: .page)
    }

    /// What is in the window right now, in the display's pixels.
    func snapshot() async throws -> CGImage {
        let settings = WKSnapshotConfiguration()
        settings.rect = view.bounds
        settings.afterScreenUpdates = true
        let image = try await view.takeSnapshot(configuration: settings)
        guard let drawn = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw PackError("the page was not drawn")
        }
        return drawn
    }

    /// Looks for text that is cut off, on top of other text, or too small for the App Store's thumbnails.
    func problems(of index: Int) async throws -> [PageProblem] {
        let found = try await run(
            """
            const problems = [];
            const shot = document.querySelectorAll(`[${part}]`)[index];
            {
              const frame = shot.getBoundingClientRect();
              const texts = [...shot.querySelectorAll("[data-copy]")].filter(e => e.textContent.trim()).map(e => {
                const range = document.createRange();
                range.selectNodeContents(e);
                return { key: e.dataset.copy, e, box: range.getBoundingClientRect() };
              });
              const say = what => problems.push([shot.getAttribute(part), what]);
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
            """, ["part": part, "index": index])
        return (found as? [[String]] ?? []).map { PageProblem(part: $0[0], what: $0[1]) }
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
