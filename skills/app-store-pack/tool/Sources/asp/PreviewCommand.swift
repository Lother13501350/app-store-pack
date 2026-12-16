import AppKit
import Foundation
import PackKit

@MainActor
func runPreview(_ words: [String]) async throws {
    let arguments = try Arguments(words, options: ["locale", "out"])
    let edits =
        try arguments.positional.isEmpty
        ? edits(in: fileURL("AppStorePack/previews")) : arguments.positional.map(fileURL)
    let specs = try AppleSpecs.load()
    // WebKit needs an application, though not one that shows up in the Dock.
    NSApplication.shared.setActivationPolicy(.prohibited)
    var failed = false
    for edit in edits.map(\.standardizedFileURL) {
        let pack = edit.deletingLastPathComponent().deletingLastPathComponent()
        let output = arguments["out"].map(fileURL) ?? pack.appending(path: "out")
        let preview = Preview(edit: edit, pack: pack, specs: specs)
        let locales = try arguments["locale"].map { $0.split(separator: ",").map(String.init) } ?? preview.locales()
        for locale in locales {
            let folder = output.appending(path: locale).appending(path: "previews")
            let result = try await preview.run(locale: locale, into: folder) { print("  \($0)") }
            let check = await checkPreview(result.film, specs: specs)
            let facts = ["size", "fps", "mbps"].compactMap { key in
                check.facts[key].map { "\($0) \(key == "size" ? "" : key)" }
            }
            print(
                "\(locale)  \(result.displayClass)  \(String(format: "%.1f s", result.seconds))  "
                    + facts.joined(separator: "  ") + "  \(result.film.path)")
            print("  one picture a second: \(result.overview.path)")
            print(String(format: "  poster frame: choose %.2f s in App Store Connect", result.posterSeconds))
            for problem in result.problems.map(\.description) + check.errors { print("  FIX  \(problem)") }
            for warning in result.notes + check.warnings { print("  note \(warning)") }
            failed = failed || !result.problems.isEmpty || !check.errors.isEmpty
        }
    }
    let limit = specs.previews.maxPerSet
    if edits.count > limit {
        print("FIX  \(edits.count) previews; Apple takes \(limit) per language")
        failed = true
    }
    if failed { exit(1) }
}

private func edits(in folder: URL) throws -> [URL] {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    let edits = files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
    guard !edits.isEmpty else { throw PackError("there is no edit, such as main.json, in \(folder.path)") }
    return edits
}
