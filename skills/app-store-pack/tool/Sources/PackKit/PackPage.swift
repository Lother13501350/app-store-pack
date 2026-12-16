import Foundation

/// What a pack says about itself: a page to look through, and how to upload it.
enum PackPage {
    static func html(_ listings: [Pack.Listing], checks: [CheckResult], specs: AppleSpecs) -> String {
        let failed = checks.filter { !$0.passed }
        let verdict =
            failed.isEmpty
            ? "All \(checks.count) checks against Apple's published requirements passed."
            : "\(failed.count) of \(checks.count) checks failed."
        let errors = failed.map { "<li><b>\(escape($0.file))</b> \(escape($0.errors.joined(separator: "; ")))</li>" }
        return """
            <!doctype html>
            <html lang="en">
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width">
            <title>App Store pack</title>
            <style>
              :root { color-scheme: light dark; --ink: #1d1d1f; --soft: #6e6e73; --line: #d2d2d7; --page: #fff; }
              @media (prefers-color-scheme: dark) {
                :root { --ink: #f5f5f7; --soft: #a1a1a6; --line: #424245; --page: #161617; }
              }
              body { margin: 0; padding: 40px 0 80px; font: 15px/1.5 -apple-system, sans-serif; color: var(--ink);
                background: var(--page); }
              header, h2, h3, dl, .row { padding-inline: max(24px, 4vw); }
              h1 { margin: 0; font-size: 28px; }
              h2 { margin: 56px 0 0; padding-top: 24px; border-top: 1px solid var(--line); font-size: 22px; }
              h3 { margin: 28px 0 12px; font-size: 13px; font-weight: 500; color: var(--soft); }
              .row { display: flex; gap: 16px; overflow-x: auto; }
              .row img, .row video { flex: none; height: 520px; border-radius: 22px; border: 1px solid var(--line); }
              figure { flex: none; margin: 0; }
              figcaption { margin-top: 8px; color: var(--soft); }
              dt { margin-top: 16px; color: var(--soft); font-size: 13px; }
              dd { margin: 2px 0 0; max-width: 70ch; white-space: pre-wrap; }
            </style>
            <header>
              <h1>App Store pack</h1>
              <p>\(verdict) Whether the pictures tell the truth about the app is for a person to check.</p>
              \(errors.isEmpty ? "" : "<ul>\(errors.joined())</ul>")
            </header>
            \(listings.map { section($0, specs: specs) }.joined(separator: "\n"))
            </html>

            """
    }

    private static func section(_ listing: Pack.Listing, specs: AppleSpecs) -> String {
        var parts = ["<section>", "<h2>\(escape(listing.locale))</h2>"]
        if !listing.films.isEmpty {
            parts.append("<h3>App Preview</h3><div class=\"row\">")
            for film in listing.films {
                let poster = film.picture.map { " poster=\"\(link($0))\"" } ?? ""
                parts.append(
                    "<figure><video controls preload=\"metadata\" src=\"\(link(film.path))\"\(poster)></video>")
                let moment = film.poster.map { "poster frame at \(seconds($0))" } ?? film.name
                parts.append("<figcaption>\(escape(moment))</figcaption></figure>")
            }
            parts.append("</div>")
        }
        for (display, files) in listing.shots {
            parts.append("<h3>\(escape(display.name)), \(files.count) screenshots</h3><div class=\"row\">")
            parts += files.map { "<img loading=\"lazy\" src=\"\(link($0))\" alt=\"\">" }
            parts.append("</div>")
        }
        if !listing.texts.isEmpty {
            parts.append("<h3>Text</h3><dl>")
            for (limit, text) in listing.texts {
                let name = limit.file.replacingOccurrences(of: ".txt", with: "").replacingOccurrences(
                    of: "_", with: " ")
                parts.append("<dt>\(name), \(text.count) of \(limit.limit)</dt><dd>\(escape(text))</dd>")
            }
            parts.append("</dl>")
        }
        return (parts + ["</section>"]).joined(separator: "\n")
    }

    /// - Parameter place: the pack's path, from where fastlane runs
    static func steps(_ listings: [Pack.Listing], specs: AppleSpecs, at place: String) -> String {
        let films = listings.flatMap { listing in listing.films.map { (listing.locale, $0) } }
        let posters = films.compactMap { locale, film in
            film.poster.map { "| \(locale) | `\((film.path as NSString).lastPathComponent)` | \(seconds($0)) |" }
        }
        let hasText = listings.contains { !$0.texts.isEmpty }
        var parts = [
            """
            # Uploading this pack

            Look through `index.html` first.

            ## By hand

            1. In App Store Connect, open the app, then the version to submit.
            2. Choose a language at the top right.
            """
        ]
        var steps: [String] = []
        if !films.isEmpty {
            let displays = Set(films.map(\.1.slot)).sorted().compactMap { slot in
                films.first { $0.1.slot == slot }.map { film in
                    "`\(slot)` is \(specs.previewClass(film.1.display)?.name ?? film.1.display)"
                }
            }
            steps.append(
                "Drag the films in `app_previews/<language>/` into the largest display of their kind: "
                    + displays.joined(separator: "; ") + ".")
        }
        if listings.contains(where: { !$0.shots.isEmpty }) {
            steps.append(
                "Drag the files in `screenshots/<language>/` into the display each is named after, in order. Displays "
                    + "without their own show the next larger ones, scaled.")
        }
        if hasText { steps.append("Paste the texts in `metadata/<language>/`.") }
        steps.append("Do the same for the next language, then save.")
        parts.append(steps.enumerated().map { "\($0.offset + 3). \($0.element)" }.joined(separator: "\n"))
        if !posters.isEmpty {
            parts.append(
                """

                A film takes up to 24 hours to be processed. Then set its poster frame, the picture people see before it plays:

                | Language | Film | Poster frame |
                |---|---|---|
                """)
            parts.append(posters.joined(separator: "\n"))
        }
        var options = ["  skip_binary_upload: true,", "  submit_for_review: false"]
        if !hasText { options.insert("  skip_metadata: true,", at: 0) }
        if hasText { options.insert("  metadata_path: \"\(place)/metadata\",", at: 0) }
        if !films.isEmpty { options.insert("  app_previews_path: \"\(place)/app_previews\",", at: 0) }
        if listings.contains(where: { !$0.shots.isEmpty }) {
            options.insert("  screenshots_path: \"\(place)/screenshots\",", at: 0)
        }
        parts.append(
            """

            ## With fastlane

            The folders are laid out the way `deliver` reads them. Films need fastlane 2.233.1 or later.

            ```ruby
            deliver(
            \(options.joined(separator: "\n"))
            )
            ```

            `deliver` sets one poster frame for every film, so set them by hand afterwards.

            """)
        return parts.joined(separator: "\n")
    }

    private static func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }

    private static func link(_ path: String) -> String {
        escape(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
