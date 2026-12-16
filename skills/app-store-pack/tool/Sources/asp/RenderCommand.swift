import AppKit
import Foundation
import PackKit

@MainActor
func runRender(_ words: [String]) async throws {
    let arguments = try Arguments(words, options: ["locale", "size", "out"])
    let page = fileURL(arguments.positional.first ?? "AppStorePack/screenshots/index.html").standardizedFileURL
    let pack = page.deletingLastPathComponent().deletingLastPathComponent()
    let output = arguments["out"].map(fileURL) ?? pack.appending(path: "out")
    let specs = try AppleSpecs.load()
    let displays = try (arguments["size"] ?? "iphone-6.3,iphone-6.9").split(separator: ",").map { id in
        guard let display = specs.screenshotClass(String(id)), let size = display.portrait.first else {
            let known = specs.screenshots.classes.map(\.id).joined(separator: ", ")
            throw PackError("unknown size \"\(id)\"; one of \(known)")
        }
        return (display.id, size)
    }
    let locales =
        try arguments["locale"].map { $0.split(separator: ",").map(String.init) } ?? Render.locales(beside: page)

    // WebKit needs an application, though not one that shows up in the Dock.
    NSApplication.shared.setActivationPolicy(.prohibited)
    let render = Render(page: page, pack: pack)
    var failed = false
    for locale in locales {
        for (id, size) in displays {
            let folder = output.appending(path: locale).appending(path: "screenshots").appending(path: id)
            let result = try await render.run(locale: locale, size: size, into: folder)
            print("\(locale)  \(id)  \(size)  \(result.files.count) screenshots  \(folder.path)")
            print("  side by side: \(result.overview.path)")
            let refused = result.files.map { checkScreenshot($0, specs: specs) }.flatMap(\.errors)
            for problem in result.problems.map(\.description) + refused { print("  FIX  \(problem)") }
            failed = failed || !result.problems.isEmpty || !refused.isEmpty
        }
    }
    if failed { exit(1) }
}
