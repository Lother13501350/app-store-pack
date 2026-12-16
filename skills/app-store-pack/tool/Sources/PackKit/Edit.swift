import Foundation

/// How one App Preview is cut from takes. The same edit serves every language: it points at the marks of a take, and
/// those are at other seconds in each.
public struct Edit: Decodable, Equatable, Sendable {
    public struct Sound: Decodable, Equatable, Sendable {
        public var file: String
        public var at: String
        public var volume: Double?

        private enum CodingKeys: String, CodingKey, CaseIterable { case file, at, volume }

        public init(from decoder: Decoder) throws {
            try decoder.refuseUnknownKeys(CodingKeys.allCases.map(\.rawValue))
            let values = try decoder.container(keyedBy: CodingKeys.self)
            file = try values.decode(String.self, forKey: .file)
            at = try values.decode(String.self, forKey: .at)
            volume = try values.decodeIfPresent(Double.self, forKey: .volume)
        }
    }

    public struct Music: Decodable, Equatable, Sendable {
        public var file: String
        public var volume: Double?

        private enum CodingKeys: String, CodingKey, CaseIterable { case file, volume }

        public init(from decoder: Decoder) throws {
            try decoder.refuseUnknownKeys(CodingKeys.allCases.map(\.rawValue))
            let values = try decoder.container(keyedBy: CodingKeys.self)
            file = try values.decode(String.self, forKey: .file)
            volume = try values.decodeIfPresent(Double.self, forKey: .volume)
        }
    }

    /// A part of a take, as it plays.
    public struct Clip: Decodable, Equatable, Sendable {
        /// The flow's id.
        public var take: String
        /// A mark, with or without seconds added to it (`printed`, `printed+0.5`), `start`, `end`, or seconds.
        ///
        /// How long an app takes to answer a tap differs with every take, so `change after tapped` is the moment after
        /// a mark when another screen shows.
        public var from: String?
        public var to: String?
        /// The longest the picture may stand still. A tool works an app more slowly than a person.
        public var pause: Double?
        public var speed: Double?
        /// How long the last frame stays.
        public var hold: Double?
        /// How long it takes to come in over the clip before.
        public var dissolve: Double?
        /// How large the app is at the clip's start and end, where 1 fills the frame.
        public var zoom: [Double]?
        /// What a zoom moves towards, as parts of the width and height.
        public var focus: [Double]?
        /// The `data-caption` shown over it. Clips in a row with the same one share it.
        public var caption: String?
        public var sounds: [Sound]?

        private enum CodingKeys: String, CodingKey, CaseIterable {
            case take, from, to, pause, speed, hold, dissolve, zoom, focus, caption, sounds
        }

        public init(from decoder: Decoder) throws {
            try decoder.refuseUnknownKeys(CodingKeys.allCases.map(\.rawValue))
            let values = try decoder.container(keyedBy: CodingKeys.self)
            take = try values.decode(String.self, forKey: .take)
            from = try values.decodeIfPresent(String.self, forKey: .from)
            to = try values.decodeIfPresent(String.self, forKey: .to)
            pause = try values.decodeIfPresent(Double.self, forKey: .pause)
            speed = try values.decodeIfPresent(Double.self, forKey: .speed)
            hold = try values.decodeIfPresent(Double.self, forKey: .hold)
            dissolve = try values.decodeIfPresent(Double.self, forKey: .dissolve)
            zoom = try values.decodeIfPresent([Double].self, forKey: .zoom)
            focus = try values.decodeIfPresent([Double].self, forKey: .focus)
            caption = try values.decodeIfPresent(String.self, forKey: .caption)
            sounds = try values.decodeIfPresent([Sound].self, forKey: .sounds)
            if let problem {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: problem))
            }
        }

        private var problem: String? {
            if take.contains("/") || take.hasPrefix(".") || take.isEmpty { return "take must be a flow's id" }
            if let speed, !(0.25...8).contains(speed) { return "speed must be between 0.25 and 8" }
            if let pause, !(0...30).contains(pause) { return "pause must be between 0 and 30 seconds" }
            if let hold, !(0...30).contains(hold) { return "hold must be between 0 and 30 seconds" }
            if let dissolve, !(0...2).contains(dissolve) { return "dissolve must be between 0 and 2 seconds" }
            if let zoom, zoom.count != 2 || zoom.contains(where: { !(1...3).contains($0) }) {
                return "zoom must be two numbers between 1 and 3, the size at the start and at the end"
            }
            if let focus, focus.count != 2 || focus.contains(where: { !(0...1).contains($0) }) {
                return "focus must be two numbers between 0 and 1, across and down"
            }
            return nil
        }
    }

    public var clips: [Clip]
    /// A moment like a clip's, in the first clip that shows it. Five seconds into the film without one.
    public var poster: String?
    public var music: Music?

    private enum CodingKeys: String, CodingKey, CaseIterable { case clips, poster, music }

    public init(from decoder: Decoder) throws {
        try decoder.refuseUnknownKeys(CodingKeys.allCases.map(\.rawValue) + ["$schema"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        clips = try values.decode([Clip].self, forKey: .clips)
        poster = try values.decodeIfPresent(String.self, forKey: .poster)
        music = try values.decodeIfPresent(Music.self, forKey: .music)
        guard !clips.isEmpty else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "an edit needs a clip"))
        }
    }

    public static func read(_ file: URL) throws -> Edit {
        guard let data = try? Data(contentsOf: file) else { throw PackError("there is no \(file.path)") }
        do {
            return try JSONDecoder().decode(Edit.self, from: data)
        } catch let error as DecodingError {
            throw PackError("\(file.lastPathComponent): \(explain(error))")
        }
    }
}

extension Take {
    /// The second in the recording that an edit means by `printed+0.5`.
    ///
    /// - Parameter change: when the screen changes after a second, or nil when it doesn't
    func time(of moment: String, length: Double, change: (Double) throws -> Double?) throws -> Double {
        guard let parts = moment.wholeMatch(of: /change after (.+?)([+-]\d{1,6}(?:\.\d+)?)?/) else {
            return try time(of: moment, length: length)
        }
        // A mark's own name may look like one with seconds added.
        let whole = [parts.1, parts.2 ?? ""].joined()
        let (mark, added) =
            time(ofMark: whole) != nil ? (whole, 0) : (String(parts.1), parts.2.flatMap { Double($0) } ?? 0)
        guard let time = try change(try time(of: mark, length: length)) else {
            throw PackError("the screen doesn't change after \"\(mark)\" in \(flow)")
        }
        return time + added
    }

    func time(of moment: String, length: Double) throws -> Double {
        func named(_ name: String) -> Double? {
            switch name {
            case "start": 0
            case "end": length
            default: time(ofMark: name)
            }
        }
        // A mark's own name may look like one with seconds added, so it goes first.
        if let time = named(moment) { return time }
        if moment.wholeMatch(of: /\d{1,6}(\.\d+)?/) != nil, let time = Double(moment) { return time }
        if let parts = moment.wholeMatch(of: /(.+?)([+-]\d{1,6}(?:\.\d+)?)/), let time = named(String(parts.1)),
            let added = Double(parts.2)
        {
            return time + added
        }
        let marks = moments.filter { $0.kind == "mark" }.map(\.name) + ["start", "end"]
        throw PackError("\(flow) has no moment \"\(moment)\"; it has \(marks.joined(separator: ", "))")
    }
}

/// When everything in an edit plays, in frames of the finished film.
struct Timeline: Equatable {
    struct Placed: Equatable {
        /// The take's frames, one for every frame this clip plays.
        var frames: [Int]
        /// The part of the take it was made from, of which pauses may be left out.
        var range: Range<Int>
        var start: Int
        /// How many frames it takes to come in.
        var dissolve: Int
        var end: Int { start + frames.count }
    }

    struct Caption: Equatable {
        var name: String
        var start: Int
        var end: Int
    }

    var placed: [Placed] = []
    var captions: [Caption] = []
    var length: Int { placed.last?.end ?? 0 }

    /// - Parameters:
    ///   - ranges: the part of its take each clip is made from
    ///   - frames: what each clip plays, from `played`
    init(_ clips: [Edit.Clip], ranges: [Range<Int>], frames: [[Int]], rate: Double) throws {
        for (number, clip) in clips.enumerated() {
            let frames = frames[number]
            let wanted = Int(((clip.dissolve ?? 0) * rate).rounded())
            let dissolve = number == 0 ? 0 : wanted
            let before = placed.last?.frames.count ?? .max
            guard !frames.isEmpty, dissolve < frames.count, dissolve < before else {
                throw PackError("clip \(number + 1) is too short for its dissolve")
            }
            placed.append(Placed(frames: frames, range: ranges[number], start: length - dissolve, dissolve: dissolve))
        }
        for (number, clip) in clips.enumerated() {
            let end = number + 1 < placed.count ? placed[number + 1].start : length
            guard let name = clip.caption else { continue }
            if number > 0, clips[number - 1].caption == name {
                captions[captions.count - 1].end = end
            } else {
                captions.append(Caption(name: name, start: placed[number].start, end: end))
            }
        }
    }

    /// The take's frames a clip plays, after its pauses are shortened and its speed is set.
    ///
    /// - Parameter moved: for every frame of the range, whether the picture had changed
    static func played(_ range: Range<Int>, moved: [Bool], clip: Edit.Clip, rate: Double) -> [Int] {
        var kept: [Int] = []
        var still = 0
        let pause = clip.pause.map { Int(($0 * rate).rounded()) }
        for (frame, moved) in zip(range, moved) {
            still = moved ? 0 : still + 1
            if let pause, still > pause { continue }
            kept.append(frame)
        }
        guard !kept.isEmpty else { return [] }
        let speed = clip.speed ?? 1
        let count = max(1, Int((Double(kept.count) / speed).rounded()))
        var out = (0..<count).map { kept[min(Int(Double($0) * speed), kept.count - 1)] }
        out += Array(repeating: kept[kept.count - 1], count: Int(((clip.hold ?? 0) * rate).rounded()))
        return out
    }

    /// Where a frame of a take is in the film: the first that shows it, or the nearest to it when it was left out.
    func frame(showing source: Int, in clip: Int) -> Int? {
        let part = placed[clip]
        guard part.range.contains(source) else { return nil }
        return part.start + (part.frames.firstIndex { $0 >= source } ?? part.frames.count - 1)
    }
}
