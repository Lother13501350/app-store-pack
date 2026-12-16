import AVFoundation
import Foundation

/// Gathers what was rendered and cut into one folder, laid out the way fastlane uploads it, with a page to look through
/// and the steps to upload it by hand.
public struct Pack {
    public struct Result: Sendable {
        public var folder: URL
        public var checks: [CheckResult]
        /// What is worth knowing but not wrong.
        public var notes: [String]
    }

    struct Film {
        /// Where it is inside the pack.
        var path: String
        var name: String
        var slot: String
        var display: String
        var poster: Double?
        var picture: String?
    }

    struct Listing {
        var locale: String
        /// Paths inside the pack, under the display they are for.
        var shots: [(display: DisplayClass, files: [String])] = []
        var films: [Film] = []
        var texts: [(limit: AppleSpecs.TextLimit, text: String)] = []
    }

    /// Left in every pack, so that only a pack is ever replaced.
    static let marker = ".app-store-pack"

    /// App Store Connect's name for the display a film is uploaded to. The others show the same film scaled.
    static let slots = [
        "iphone": "IPHONE_67", "iphone-5.5": "IPHONE_55", "iphone-4.7": "IPHONE_47", "ipad": "IPAD_PRO_3GEN_129",
        "ipad-9.7": "IPAD_97",
    ]

    /// Store text that is uploaded but has no limit to check.
    static let links = ["support_url.txt", "marketing_url.txt", "privacy_url.txt"]

    private let source: URL
    private let text: URL?
    private let specs: AppleSpecs
    private let files = FileManager.default

    /// - Parameters:
    ///   - source: the AppStorePack folder
    ///   - text: a folder with store text in one folder per language, as fastlane keeps it
    public init(_ source: URL, text: URL?, specs: AppleSpecs) {
        (self.source, self.text, self.specs) = (source, text, specs)
    }

    public func build(into target: URL) async throws -> Result {
        if files.fileExists(atPath: target.path) {
            guard let inside = try? files.contentsOfDirectory(atPath: target.path) else {
                throw PackError("\(target.path) is not a folder")
            }
            guard inside.isEmpty || inside.contains(Self.marker) else {
                throw PackError("\(target.path) holds something other than a pack; choose an empty folder")
            }
        }
        let work = target.deletingLastPathComponent().appending(
            path: ".\(target.lastPathComponent)-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }

        var notes: [String] = []
        var listings: [Listing] = []
        for locale in locales() {
            var listing = Listing(locale: locale)
            listing.shots = try screenshots(locale, into: work, notes: &notes)
            listing.films = try await previews(locale, into: work, notes: &notes)
            listing.texts = try texts(locale, into: work)
            if !listing.shots.isEmpty || !listing.films.isEmpty || !listing.texts.isEmpty { listings.append(listing) }
        }
        guard listings.contains(where: { !$0.shots.isEmpty || !$0.films.isEmpty }) else {
            throw PackError("there is nothing in \(source.appending(path: "out").path); run asp render or asp preview")
        }
        notes += gaps(in: listings)

        let checks = try await checkFolder(work, specs: specs)
        try Data(PackPage.html(listings, checks: checks, specs: specs).utf8).write(
            to: work.appending(path: "index.html"))
        try Data(PackPage.steps(listings, specs: specs, at: place(of: target)).utf8).write(
            to: work.appending(path: "UPLOAD.md"))
        try Data().write(to: work.appending(path: Self.marker))
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try files.moveItem(at: work, to: target)
        return Result(folder: target, checks: checks, notes: notes)
    }

    // MARK: - Gathering

    private func locales() -> [String] {
        let folders = [source.appending(path: "out"), text].compactMap { $0 }
        let names = folders.flatMap { (try? files.contentsOfDirectory(atPath: $0.path)) ?? [] }
        return Set(names).intersection(specs.locales).sorted()
    }

    private func screenshots(
        _ locale: String, into work: URL, notes: inout [String]
    ) throws -> [(display: DisplayClass, files: [String])] {
        let folder = source.appending(path: "out/\(locale)/screenshots")
        var found: [(DisplayClass, [String])] = []
        for display in specs.screenshots.classes {
            let shots = list(folder.appending(path: display.id)).filter { $0.pathExtension == "png" }
            guard let oldest = shots.compactMap(modified).min() else { continue }
            let target = try made("screenshots/\(locale)", in: work)
            let paths = try shots.map { shot in
                let name = "\(display.id)_\(shot.lastPathComponent)"
                try files.copyItem(at: shot, to: target.appending(path: name))
                return "screenshots/\(locale)/\(name)"
            }
            found.append((display, paths))
            let design = source.appending(path: "screenshots")
            let sources = [design.appending(path: "index.html"), design.appending(path: "copy/\(locale).json")]
            if sources.compactMap(modified).contains(where: { $0 > oldest }) {
                notes.append("\(locale): the \(display.id) screenshots are older than their page; run asp render")
            }
        }
        return found
    }

    private func previews(_ locale: String, into work: URL, notes: inout [String]) async throws -> [Film] {
        var films: [Film] = []
        let made = list(source.appending(path: "out/\(locale)/previews"))
        for file in made where specs.previews.extensions.contains(file.pathExtension.lowercased()) {
            let name = file.deletingPathExtension().lastPathComponent
            let edit = source.appending(path: "previews/\(name).json")
            guard let changed = modified(edit) else {
                notes.append("\(locale): \(file.lastPathComponent) was left out, as there is no previews/\(name).json")
                continue
            }
            let design = source.appending(path: "previews")
            let sources = [design.appending(path: "index.html"), design.appending(path: "copy/\(locale).json")]
            if let cut = modified(file), ([changed] + sources.compactMap(modified)).contains(where: { $0 > cut }) {
                notes.append("\(locale): \(file.lastPathComponent) is older than its edit; run asp preview")
            }
            let display = await checkPreview(file, specs: specs).displayClass
            guard let display, let slot = Self.slots[display] else {
                throw PackError("\(file.path) is not a size App Store Connect takes; run asp check on it")
            }
            let target = try self.made("app_previews/\(locale)", in: work)
            let number = films.filter { $0.slot == slot }.count + 1
            let stem = "\(slot)_\(String(format: "%02d", number))_\(name)"
            try files.copyItem(at: file, to: target.appending(path: "\(stem).\(file.pathExtension)"))
            var film = Film(
                path: "app_previews/\(locale)/\(stem).\(file.pathExtension)", name: name, slot: slot, display: display)
            film.poster = Preview.Facts.read(beside: file)?.posterSeconds
            let picture = file.deletingLastPathComponent().appending(path: "poster-\(name).png")
            if files.fileExists(atPath: picture.path) {
                film.picture = "app_previews/\(locale)/poster-\(stem).png"
                try files.copyItem(at: picture, to: target.appending(path: "poster-\(stem).png"))
            }
            films.append(film)
        }
        return films
    }

    private func texts(_ locale: String, into work: URL) throws -> [(limit: AppleSpecs.TextLimit, text: String)] {
        guard let text else { return [] }
        let folder = text.appending(path: locale)
        // Only what belongs to the listing. The same folder can hold a reviewer's name and telephone number.
        for name in specs.text.map(\.file) + Self.links {
            let file = folder.appending(path: name)
            guard files.fileExists(atPath: file.path) else { continue }
            try files.copyItem(at: file, to: try made("metadata/\(locale)", in: work).appending(path: name))
        }
        return specs.text.compactMap { limit in
            let file = folder.appending(path: limit.file)
            let text = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.flatMap { $0.isEmpty ? nil : (limit, $0) }
        }
    }

    /// What one language has and another lacks, and languages App Store Connect doesn't know.
    private func gaps(in listings: [Listing]) -> [String] {
        var notes: [String] = []
        let made = list(source.appending(path: "out")).filter { folder in
            ["screenshots", "previews"].contains { files.fileExists(atPath: folder.appending(path: $0).path) }
        }
        let written = (text.map(list) ?? []).filter { folder in
            specs.text.contains { files.fileExists(atPath: folder.appending(path: $0.file).path) }
        }
        for name in Set((made + written).map(\.lastPathComponent)).subtracting(specs.locales).sorted() {
            let near = specs.locales.filter {
                $0.prefix(2).lowercased() == name.prefix(2).lowercased() && name != "default"
            }
            .joined(separator: ", ")
            notes.append(
                "\(name) was left out, as App Store Connect has no such language"
                    + (near.isEmpty ? "" : "; it has \(near)"))
        }
        func missing(_ what: String, _ has: (Listing) -> Bool) {
            guard listings.contains(where: has) else { return }
            notes += listings.filter { !has($0) }.map {
                "\($0.locale) has no \(what); the store shows another language's"
            }
        }
        missing("screenshots") { !$0.shots.isEmpty }
        missing("App Preview") { !$0.films.isEmpty }
        return notes
    }

    // MARK: - Files

    /// The pack's path as seen from the app's repository, where fastlane runs.
    private func place(of target: URL) -> String {
        let root = source.standardizedFileURL.deletingLastPathComponent().path + "/"
        let path = target.standardizedFileURL.path
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }

    private func list(_ folder: URL) -> [URL] {
        let found = try? files.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return (found ?? []).sorted { $0.path < $1.path }
    }

    private func made(_ path: String, in work: URL) throws -> URL {
        let folder = work.appending(path: path)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func modified(_ file: URL) -> Date? {
        (try? files.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }
}
