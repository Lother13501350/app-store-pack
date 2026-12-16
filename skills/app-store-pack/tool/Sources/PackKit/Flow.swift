// The steps that operate an app while it is recorded. This file is compiled into both the `asp` tool,
// which validates flows, and the runner on the device, which performs them: Foundation only.
import Foundation

/// How a step points at something on screen.
///
/// In JSON, a plain string matches an accessibility identifier or a label; an object is more exact.
/// `x` and `y` are fractions of the screen, for canvases and games that expose no elements.
public struct Target: Equatable, Sendable, Codable {
    public var any: String?
    public var id: String?
    public var label: String?
    public var contains: String?
    /// An element kind such as `button` or `textField`, to tell equal labels apart.
    public var kind: String?
    /// Which match to use when there are several, from 0.
    public var index: Int?
    public var x: Double?
    public var y: Double?
    /// Touches this many points right of and below the element's middle, for things that expose no element themselves.
    public var offset: [Double]?

    public init(
        any: String? = nil, id: String? = nil, label: String? = nil, contains: String? = nil, kind: String? = nil,
        index: Int? = nil, x: Double? = nil, y: Double? = nil, offset: [Double]? = nil
    ) {
        self.any = any
        self.id = id
        self.label = label
        self.contains = contains
        self.kind = kind
        self.index = index
        self.x = x
        self.y = y
        self.offset = offset
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, label, contains, kind, index, x, y, offset }

    public init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            self.init(any: text)
            return
        }
        try decoder.refuseUnknownKeys(CodingKeys.allCases.map(\.rawValue))
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decodeIfPresent(String.self, forKey: .id),
            label: try values.decodeIfPresent(String.self, forKey: .label),
            contains: try values.decodeIfPresent(String.self, forKey: .contains),
            kind: try values.decodeIfPresent(String.self, forKey: .kind),
            index: try values.decodeIfPresent(Int.self, forKey: .index),
            x: try values.decodeIfPresent(Double.self, forKey: .x),
            y: try values.decodeIfPresent(Double.self, forKey: .y),
            offset: try values.decodeIfPresent([Double].self, forKey: .offset))
        if let problem {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: problem))
        }
    }

    public func encode(to encoder: Encoder) throws {
        if let any {
            var value = encoder.singleValueContainer()
            try value.encode(any)
            return
        }
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(id, forKey: .id)
        try values.encodeIfPresent(label, forKey: .label)
        try values.encodeIfPresent(contains, forKey: .contains)
        try values.encodeIfPresent(kind, forKey: .kind)
        try values.encodeIfPresent(index, forKey: .index)
        try values.encodeIfPresent(x, forKey: .x)
        try values.encodeIfPresent(y, forKey: .y)
        try values.encodeIfPresent(offset, forKey: .offset)
    }

    public var isPoint: Bool { x != nil && y != nil }

    private var problem: String? {
        if (x == nil) != (y == nil) { return "a point needs both x and y" }
        if let offset {
            if offset.count != 2 { return "an offset is two numbers: points to the right and points down" }
            if isPoint { return "an offset goes with an element, not with x and y" }
        }
        if let x, let y {
            return (0...1).contains(x) && (0...1).contains(y) ? nil : "x and y are fractions of the screen, from 0 to 1"
        }
        return id == nil && label == nil && contains == nil && kind == nil
            ? "a target needs id, label, contains, kind or x and y" : nil
    }
}

public enum Direction: String, Codable, Sendable { case up, down, left, right }

/// One thing to do. In JSON each step is an object with one action: `{ "tap": "Add" }`.
public enum Step: Equatable, Sendable {
    case tap(Target)
    case doubleTap(Target)
    case press(Target, seconds: Double)
    /// Types into the focused field, or taps a field first. Letters go in one at a time, like a person's.
    case type(String, into: Target?)
    /// `up` moves the finger up, so the content below comes into view.
    case swipe(Direction, on: Target?)
    /// Swipes until the target is on screen.
    case scrollTo(Target, Direction)
    case drag(from: Target, to: Target, seconds: Double)
    case wait(Target, timeout: Double)
    case waitGone(Target, timeout: Double)
    /// Leaves the screen alone, so a viewer can read it.
    case hold(Double)
    /// Names this moment, for the edit to cut on.
    case mark(String)
    /// Keeps a full-resolution screenshot.
    case shot(String)
    /// Keeps the screen's element tree, for whoever writes the flow.
    case inspect(String)
}

extension Step {
    /// The most seconds this step can take by itself, on top of finding its target.
    public var longest: Double {
        switch self {
        case .press(_, let seconds), .hold(let seconds), .drag(_, _, let seconds): seconds
        case .wait(_, let timeout), .waitGone(_, let timeout): timeout
        case .type(let text, _): Double(text.count) * 0.5
        default: 0
        }
    }
}

extension Step: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case tap, doubleTap, press, type, swipe, scrollTo, drag, wait, waitGone, hold, mark, shot, inspect
        // options
        case seconds, into, on, direction, to, timeout
    }

    private static let actions: [CodingKeys] = [
        .tap, .doubleTap, .press, .type, .swipe, .scrollTo, .drag, .wait, .waitGone, .hold, .mark, .shot, .inspect,
    ]

    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(CodingKeys.allCases.map(\.rawValue))
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let found = Self.actions.filter(values.contains)
        guard let action = found.first, found.count == 1 else {
            let what =
                found.isEmpty
                ? "no action" : "\(found.count) actions (\(found.map(\.rawValue).joined(separator: ", ")))"
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "a step has exactly one action; this one has \(what)"))
        }
        func target(_ key: CodingKeys) throws -> Target { try values.decode(Target.self, forKey: key) }
        func number(_ key: CodingKeys, _ fallback: Double) throws -> Double {
            try values.decodeIfPresent(Double.self, forKey: key) ?? fallback
        }
        switch action {
        case .tap: self = try .tap(target(.tap))
        case .doubleTap: self = try .doubleTap(target(.doubleTap))
        case .press: self = try .press(target(.press), seconds: number(.seconds, 1))
        case .type:
            self = try .type(
                values.decode(String.self, forKey: .type), into: values.decodeIfPresent(Target.self, forKey: .into))
        case .swipe:
            self = try .swipe(
                values.decode(Direction.self, forKey: .swipe), on: values.decodeIfPresent(Target.self, forKey: .on))
        case .scrollTo:
            self = try .scrollTo(target(.scrollTo), values.decodeIfPresent(Direction.self, forKey: .direction) ?? .up)
        case .drag: self = try .drag(from: target(.drag), to: target(.to), seconds: number(.seconds, 0.6))
        case .wait: self = try .wait(target(.wait), timeout: number(.timeout, 15))
        case .waitGone: self = try .waitGone(target(.waitGone), timeout: number(.timeout, 15))
        case .hold: self = try .hold(values.decode(Double.self, forKey: .hold))
        case .mark: self = try .mark(values.decode(String.self, forKey: .mark))
        case .shot: self = try .shot(values.decode(String.self, forKey: .shot))
        default: self = try .inspect(values.decode(String.self, forKey: .inspect))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .tap(let target): try values.encode(target, forKey: .tap)
        case .doubleTap(let target): try values.encode(target, forKey: .doubleTap)
        case .press(let target, let seconds):
            try values.encode(target, forKey: .press)
            try values.encode(seconds, forKey: .seconds)
        case .type(let text, let into):
            try values.encode(text, forKey: .type)
            try values.encodeIfPresent(into, forKey: .into)
        case .swipe(let direction, let on):
            try values.encode(direction, forKey: .swipe)
            try values.encodeIfPresent(on, forKey: .on)
        case .scrollTo(let target, let direction):
            try values.encode(target, forKey: .scrollTo)
            try values.encode(direction, forKey: .direction)
        case .drag(let from, let to, let seconds):
            try values.encode(from, forKey: .drag)
            try values.encode(to, forKey: .to)
            try values.encode(seconds, forKey: .seconds)
        case .wait(let target, let timeout):
            try values.encode(target, forKey: .wait)
            try values.encode(timeout, forKey: .timeout)
        case .waitGone(let target, let timeout):
            try values.encode(target, forKey: .waitGone)
            try values.encode(timeout, forKey: .timeout)
        case .hold(let seconds): try values.encode(seconds, forKey: .hold)
        case .mark(let name): try values.encode(name, forKey: .mark)
        case .shot(let name): try values.encode(name, forKey: .shot)
        case .inspect(let name): try values.encode(name, forKey: .inspect)
        }
    }
}

/// A walk through the app: how to launch it, then what to do.
public struct Flow: Codable, Equatable, Sendable {
    public struct Launch: Codable, Equatable, Sendable {
        public var arguments: [String]?
        public var environment: [String: String]?

        public init(arguments: [String]? = nil, environment: [String: String]? = nil) {
            self.arguments = arguments
            self.environment = environment
        }
    }

    public var id: String
    public var title: String?
    public var bundleID: String
    public var launch: Launch?
    /// Buttons to press when a system alert gets in the way, first match wins: `["Don’t Allow", "不允許"]`.
    public var alertButtons: [String]?
    public var steps: [Step]

    public init(
        id: String, title: String? = nil, bundleID: String, launch: Launch? = nil, alertButtons: [String]? = nil,
        steps: [Step]
    ) {
        self.id = id
        self.title = title
        self.bundleID = bundleID
        self.launch = launch
        self.alertButtons = alertButtons
        self.steps = steps
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, title
        case bundleID = "bundleId"
        case launch, alertButtons, steps
    }

    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(CodingKeys.allCases.map(\.rawValue) + ["$schema"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title)
        bundleID = try values.decode(String.self, forKey: .bundleID)
        launch = try values.decodeIfPresent(Launch.self, forKey: .launch)
        alertButtons = try values.decodeIfPresent([String].self, forKey: .alertButtons)
        steps = try values.decode([Step].self, forKey: .steps)
    }

    /// What would go wrong before anything is launched.
    public var problems: [String] {
        var problems: [String] = []
        if id.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) == nil {
            problems.append("id \"\(id)\" should be lowercase words joined by hyphens; it names the take's folder")
        }
        if bundleID.isEmpty { problems.append("bundleId is empty") }
        if steps.isEmpty { problems.append("there are no steps") }
        var names = Set<String>()
        for (number, step) in steps.enumerated() {
            switch step {
            case .shot(let name), .mark(let name), .inspect(let name):
                if name.isEmpty || name.contains("/") {
                    problems.append("step \(number + 1): \"\(name)\" is not a usable name")
                }
                if !names.insert("\(step.kind)/\(name)").inserted {
                    problems.append("step \(number + 1): \(step.kind) \"\(name)\" is used twice")
                }
            case .hold(let seconds), .press(_, let seconds), .drag(_, _, let seconds):
                if !(0...30).contains(seconds) { problems.append("step \(number + 1): \(seconds) s is out of range") }
            case .wait(let target, _), .waitGone(let target, _), .scrollTo(let target, _), .swipe(_, .some(let target)):
                if target.offset != nil {
                    problems.append("step \(number + 1): \(step.kind) touches no single place, so offset means nothing")
                }
            default: break
            }
        }
        return problems
    }
}

extension Step {
    /// The action's name, for messages.
    public var kind: String {
        switch self {
        case .tap: "tap"
        case .doubleTap: "doubleTap"
        case .press: "press"
        case .type: "type"
        case .swipe: "swipe"
        case .scrollTo: "scrollTo"
        case .drag: "drag"
        case .wait: "wait"
        case .waitGone: "waitGone"
        case .hold: "hold"
        case .mark: "mark"
        case .shot: "shot"
        case .inspect: "inspect"
        }
    }
}

/// What the runner reports while it works, one line each, read back from the test's output and attachments.
public struct FlowEvent: Codable, Equatable, Sendable {
    public static let prefix = "ASP-EVENT "
    public static let attachment = "asp-events.json"

    public var kind: String
    public var name: String
    /// Seconds since 1970 on the device's clock.
    public var time: Double

    public init(kind: String, name: String, time: Double) {
        self.kind = kind
        self.name = name
        self.time = time
    }
}

private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension Decoder {
    /// A misspelt key is an error, not something to ignore: an agent wrote it and needs to hear about it.
    func refuseUnknownKeys(_ known: [String]) throws {
        let unknown = try container(keyedBy: AnyKey.self).allKeys.map(\.stringValue).filter { !known.contains($0) }
        guard unknown.isEmpty else {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: codingPath, debugDescription: "unknown key \(unknown.sorted().joined(separator: ", "))")
            )
        }
    }
}

/// What is wrong in a file someone wrote, and where.
public func explain(_ error: DecodingError) -> String {
    let context: DecodingError.Context
    switch error {
    case .dataCorrupted(let found), .typeMismatch(_, let found), .valueNotFound(_, let found): context = found
    case .keyNotFound(let key, let found):
        return "\(place(found)) is missing \"\(key.stringValue)\""
    @unknown default: return error.localizedDescription
    }
    return "\(place(context)): \(context.debugDescription)"
}

private func place(_ context: DecodingError.Context) -> String {
    if context.codingPath.isEmpty { return "the file" }
    return context.codingPath.map { $0.intValue.map { "[\($0 + 1)]" } ?? ".\($0.stringValue)" }.joined()
        .trimmingCharacters(in: ["."])
}
