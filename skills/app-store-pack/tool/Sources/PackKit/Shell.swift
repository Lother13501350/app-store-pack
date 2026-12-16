import Foundation

/// Runs other programs. Output can be read line by line while they work.
public enum Shell {
    public struct Output: Sendable {
        public var status: Int32
        public var text: String
    }

    /// Runs a program to its end.
    /// - Parameter onLine: called on a background thread for every line of output and error output.
    @discardableResult
    public static func run(
        _ program: String, _ arguments: [String], environment: [String: String] = [:],
        onLine: (@Sendable (String) -> Void)? = nil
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

        var all = Data()
        var line = Data()
        // Reading on this thread keeps the pipe from filling up and the lines in order.
        while case let chunk = pipe.fileHandleForReading.availableData, !chunk.isEmpty {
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
        return Output(status: process.terminationStatus, text: String(decoding: all, as: UTF8.self))
    }

    /// Runs a tool from the selected Xcode.
    @discardableResult
    public static func xcrun(_ arguments: [String], onLine: (@Sendable (String) -> Void)? = nil) throws -> Output {
        try run("/usr/bin/xcrun", arguments, onLine: onLine)
    }
}
