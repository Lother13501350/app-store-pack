import Foundation

/// Compares Apple's live spec pages with `apple-specs.json`, so a change on Apple's side is noticed
/// before someone's upload is refused.
public enum SpecWatch {
    public struct Drift: Equatable, Sendable {
        public var page: String
        public var added: [PixelSize]
        public var removed: [PixelSize]
        public var missingPhrases: [String]
        public var isEmpty: Bool { added.isEmpty && removed.isEmpty && missingPhrases.isEmpty }
    }

    /// The text of a page, tags removed and whitespace collapsed.
    public static func text(ofHTML html: String) -> String {
        html
            .replacingOccurrences(of: "(?s)<(script|style).*?</\\1>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    /// Every "1320 x 2868 pixels" on the page.
    public static func sizes(in text: String) -> Set<PixelSize> {
        let pattern = /(\d{3,4}) ?[x×] ?(\d{3,4}) ?pixels/
        return Set(
            text.matches(of: pattern).compactMap { match in
                guard let width = Int(match.1), let height = Int(match.2) else { return nil }
                return PixelSize(width, height)
            })
    }

    /// The part of a page about iPhone and iPad (Mac, Apple TV, Vision Pro and Watch are out of scope).
    static func phoneAndTablet(_ text: String) -> String {
        guard let end = text.range(of: " Mac Mac ") ?? text.range(of: " Mac Screenshot size ") else { return text }
        return String(text[..<end.lowerBound])
    }

    public static func screenshotDrift(html: String, specs: AppleSpecs) -> Drift {
        let text = phoneAndTablet(text(ofHTML: html))
        let live = sizes(in: text)
        let known = Set(specs.screenshots.classes.flatMap(\.allSizes))
        return Drift(
            page: "screenshots", added: sorted(live.subtracting(known)), removed: sorted(known.subtracting(live)),
            missingPhrases: missing(["alpha channels", "iPhone with Dynamic Island (medium display)"], in: text))
    }

    public static func previewDrift(html: String, specs: AppleSpecs) -> Drift {
        let whole = text(ofHTML: html)
        // Device resolutions are listed for reference next to the accepted ones; only the latter matter.
        let accepted = phoneAndTablet(whole).components(separatedBy: "Accepted resolutions").dropFirst()
            .map { $0.components(separatedBy: "Device resolutions")[0] }.joined(separator: " ")
        let live = sizes(in: accepted)
        let known = Set(specs.previews.classes.flatMap(\.allSizes))
        return Drift(
            page: "previews", added: sorted(live.subtracting(known)), removed: sorted(known.subtracting(live)),
            missingPhrases: missing(
                [
                    "500MB", "15 Seconds", "30 Seconds", "10-12 Mbps", "High Profile Level 4.0", "30 frames per second",
                    "256kbps AAC",
                ],
                in: whole))
    }

    private static func missing(_ phrases: [String], in text: String) -> [String] {
        phrases.filter { !text.localizedCaseInsensitiveContains($0) }
    }

    private static func sorted(_ sizes: Set<PixelSize>) -> [PixelSize] {
        sizes.sorted { ($0.width, $0.height) < ($1.width, $1.height) }
    }
}
