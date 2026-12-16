import Foundation

/// What one run of a flow left behind: a recording, screenshots, and when everything happened.
public struct Take: Codable, Equatable, Sendable {
    public struct Moment: Codable, Equatable, Sendable {
        public var kind: String
        public var name: String
        /// Seconds from the start of the recording, or from the launch when there is none.
        public var time: Double
    }

    public var flow: String
    public var locale: String?
    public var device: Device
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

/// Collects the runner's events as they arrive, and works out how far the device's clock is from this Mac's.
///
/// An event reaches the Mac a little after it happened. The smallest gap seen between sending and arriving is the
/// clocks' difference plus the shortest delay, which is close enough to cut a video by.
public final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var received: [(event: FlowEvent, arrival: Double)] = []

    public init() {}

    /// Returns the event when the line carries one.
    @discardableResult
    public func read(_ line: String, arrival: Double = Date().timeIntervalSince1970) -> FlowEvent? {
        guard let start = line.range(of: FlowEvent.prefix),
            let event = try? JSONDecoder().decode(FlowEvent.self, from: Data(line[start.upperBound...].utf8))
        else { return nil }
        lock.withLock { received.append((event, arrival)) }
        return event
    }

    /// Mac time minus device time.
    public var clockOffset: Double {
        lock.withLock { received.map { $0.arrival - $0.event.time }.min() ?? 0 }
    }

    public var events: [FlowEvent] { lock.withLock { received.map(\.event) } }

    /// The events on the recording's clock.
    public static func moments(_ events: [FlowEvent], offset: Double, start: Double) -> [Take.Moment] {
        events.filter { $0.kind != "step" }.map {
            Take.Moment(kind: $0.kind, name: $0.name, time: (($0.time + offset - start) * 1000).rounded() / 1000)
        }
    }
}
