import Foundation

/// What one run of a flow left behind: a recording, screenshots, and when everything happened.
public struct Take: Codable, Equatable, Sendable {
    public struct Moment: Codable, Equatable, Sendable {
        public var kind: String
        public var name: String
        /// Seconds from the start of the recording, which is when the app had opened.
        public var time: Double
    }

    /// What it was recorded on. Not which one: a device's name is often its owner's.
    public struct Source: Codable, Equatable, Sendable {
        public var kind: Device.Kind
        public var family: DeviceFamily
        public var model: String
        public var system: String?

        init(_ device: Device) {
            (kind, family, model, system) = (device.kind, device.family, device.model, device.system)
        }
    }

    public var flow: String
    public var locale: String?
    public var device: Source
    public var recordedAt: Date
    public var video: String?
    public var videoSize: PixelSize?
    public var shots: [String]
    public var moments: [Moment]

    public func time(ofMark name: String) -> Double? {
        moments.first { $0.kind == "mark" && $0.name == name }?.time
    }

    public static let fileName = "take.json"

    public func write(to folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: folder.appending(path: Self.fileName))
    }

    public static func read(from folder: URL) throws -> Take {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Take.self, from: Data(contentsOf: folder.appending(path: fileName)))
    }
}

/// Collects the runner's events as they arrive.
public final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var received: [FlowEvent] = []

    public init() {}

    /// Returns the event when the line carries one.
    @discardableResult
    public func read(_ line: String) -> FlowEvent? {
        guard let start = line.range(of: FlowEvent.prefix),
            let event = try? JSONDecoder().decode(FlowEvent.self, from: Data(line[start.upperBound...].utf8))
        else { return nil }
        lock.withLock { received.append(event) }
        return event
    }

    public var events: [FlowEvent] { lock.withLock { received } }
}

extension Take {
    /// The events worth keeping, in seconds from the start of the recording. Everything that happened on the device,
    /// the recording included, carries the device's own time, so no two clocks have to be compared.
    static func moments(_ events: [FlowEvent], from start: Double) -> [Moment] {
        events.filter { $0.kind != "step" && $0.kind != "state" }.map {
            Moment(kind: $0.kind, name: $0.name, time: (($0.time - start) * 1000).rounded() / 1000)
        }
    }
}
