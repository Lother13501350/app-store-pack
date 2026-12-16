import Foundation

/// A pixel size. Encoded in JSON as `[width, height]`.
public struct PixelSize: Hashable, Codable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int

    public init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }

    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        width = try values.decode(Int.self)
        height = try values.decode(Int.self)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        try values.encode(width)
        try values.encode(height)
    }

    public var rotated: PixelSize { PixelSize(height, width) }
    public var isPortrait: Bool { height >= width }
    public var description: String { "\(width)×\(height)" }
}

public enum DeviceFamily: String, Codable, Sendable, CaseIterable {
    case iphone, ipad
}

/// One of App Store Connect's display classes and the sizes it accepts.
public struct DisplayClass: Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var family: DeviceFamily
    public var portrait: [PixelSize]
    /// Only set when the landscape sizes are not the portrait ones rotated.
    public var landscape: [PixelSize]?
    public var required: Bool?
    public var requiredFrom: String?
    public var note: String?

    public var landscapeSizes: [PixelSize] { landscape ?? portrait.map(\.rotated) }
    public var allSizes: [PixelSize] { portrait + landscapeSizes }
    public func accepts(_ size: PixelSize) -> Bool { allSizes.contains(size) }
}

/// Apple's published requirements, read from `apple-specs.json` so that a change on Apple's
/// side is a change to one data file.
public struct AppleSpecs: Codable, Sendable {
    public struct Screenshots: Codable, Sendable {
        public var minPerSet: Int
        public var maxPerSet: Int
        public var classes: [DisplayClass]
    }

    public struct Previews: Codable, Sendable {
        public struct Video: Codable, Sendable {
            public var codec: String
            public var maxProfile: Int
            public var maxLevel: Int
            public var targetMbps: [Double]
        }

        public struct Audio: Codable, Sendable {
            public var codec: String
            public var kbps: Int
            public var channels: Int
            public var sampleRates: [Double]
        }

        public var maxPerSet: Int
        public var minSeconds: Double
        public var maxSeconds: Double
        public var maxBytes: Int
        public var maxFrameRate: Double
        public var defaultPosterSeconds: Double
        public var extensions: [String]
        public var video: Video
        public var audio: Audio
        public var classes: [DisplayClass]
    }

    public struct TextLimit: Codable, Sendable {
        public var key: String
        public var file: String
        public var limit: Int
        public var unit: String
        public var warnBytes: Int?
        public var note: String?
    }

    public var checkedAt: String
    public var sources: [String: URL]
    public var screenshots: Screenshots
    public var previews: Previews
    public var text: [TextLimit]
    /// App Store Connect's codes for the languages a listing can be in.
    public var locales: [String]

    public func screenshotClass(_ id: String) -> DisplayClass? {
        screenshots.classes.first { $0.id == id }
    }

    public func previewClass(_ id: String) -> DisplayClass? {
        previews.classes.first { $0.id == id }
    }

    /// The display classes that take a screenshot of this size (two can share one).
    public func screenshotClasses(accepting size: PixelSize) -> [DisplayClass] {
        screenshots.classes.filter { $0.accepts(size) }
    }

    public func previewClasses(accepting size: PixelSize) -> [DisplayClass] {
        previews.classes.filter { $0.accepts(size) }
    }

    public static func load() throws -> AppleSpecs {
        guard let url = Bundle.module.url(forResource: "apple-specs", withExtension: "json") else {
            throw PackError("apple-specs.json is missing from the build")
        }
        return try JSONDecoder().decode(AppleSpecs.self, from: Data(contentsOf: url))
    }
}

/// An error whose message is meant for the person running the tool.
public struct PackError: LocalizedError, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
