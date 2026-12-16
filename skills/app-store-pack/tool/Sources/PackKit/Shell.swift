import Foundation

/// Runs other programs. Output can be read line by line while they work.
public enum Shell {
    public struct Output: Sendable {
        public var status: Int32
        public var text: String
        /// Whether it was ended because it had printed nothing for longer than `silence`.
        public var stalled = false
    }

    /// Runs a program to its end.
    /// - Parameters:
    ///   - silence: ends the program when it prints nothing for this many seconds
    ///   - onLine: called for every line of output and error output
    @discardableResult
    public static func run(
        _ program: String, _ arguments: [String], environment: [String: String] = [:],
        silence: Double? = nil, onLine: (@Sendable (String) -> Void)? = nil
    ) throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let child = process.processIdentifier
        Children.add(child)
        defer { Children.remove(child) }
        let watch = silence.map { SilenceWatch(child, limit: $0) }
        defer { watch?.end() }

        var all = Data()
        var line = Data()
        // Reading on this thread keeps the pipe from filling up and the lines in order.
        while case let chunk = pipe.fileHandleForReading.availableData, !chunk.isEmpty {
            watch?.heard()
            all.append(chunk)
            guard let onLine else { continue }
            line.append(chunk)
            while let end = line.firstIndex(of: 0x0A) {
                onLine(String(decoding: line[line.startIndex..<end], as: UTF8.self))
                line = Data(line[line.index(after: end)...])
            }
        }
        if let onLine, !line.isEmpty { onLine(String(decoding: line, as: UTF8.self)) }
        process.waitUntilExit()
        return Output(
            status: process.terminationStatus, text: String(decoding: all, as: UTF8.self),
            stalled: watch?.fired ?? false)
    }

    /// Runs a tool from the selected Xcode.
    @discardableResult
    public static func xcrun(_ arguments: [String], onLine: (@Sendable (String) -> Void)? = nil) throws -> Output {
        try run("/usr/bin/xcrun", arguments, onLine: onLine)
    }
}

/// Ends a program that has gone quiet. A device that drops off the network leaves xcodebuild waiting forever.
private final class SilenceWatch: @unchecked Sendable {
    private let lock = NSLock()
    private let timer = DispatchSource.makeTimerSource(queue: .global())
    private var last = Date()
    private var ended = false

    init(_ child: pid_t, limit: Double) {
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let quiet = lock.withLock { -last.timeIntervalSinceNow }
            guard quiet > limit else { return }
            lock.withLock { ended = true }
            // Politely at first; xcodebuild may be stuck in a call that never returns.
            kill(child, quiet > limit + 10 ? SIGKILL : SIGTERM)
        }
        timer.resume()
    }

    func heard() { lock.withLock { last = Date() } }
    func end() { timer.cancel() }
    var fired: Bool { lock.withLock { ended } }
}

/// The programs running for this one. An agent that gives up on a command sends SIGTERM to it alone, and they would
/// otherwise stay behind and keep the device busy.
public enum Children {
    private static let capacity = 8
    // A signal handler may only touch plain memory and make simple system calls.
    nonisolated(unsafe) private static let slots = {
        let slots = UnsafeMutablePointer<pid_t>.allocate(capacity: capacity)
        slots.initialize(repeating: 0, count: capacity)
        return slots
    }()

    /// Call once, at the start of the program.
    public static func endWithThisProcess() {
        _ = slots
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number) { number in
                for index in 0..<Children.capacity where Children.slots[index] > 0 {
                    kill(Children.slots[index], SIGINT)
                }
                _exit(128 + number)
            }
        }
    }

    static func add(_ child: pid_t) {
        if let free = (0..<capacity).first(where: { slots[$0] == 0 }) { slots[free] = child }
    }

    static func remove(_ child: pid_t) {
        for index in 0..<capacity where slots[index] == child { slots[index] = 0 }
    }
}
