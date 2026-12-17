import Foundation

/// A small command line reader: `--flag`, `--option value`, `--option=value` and positional words.
public struct Arguments: Sendable {
    public private(set) var positional: [String] = []
    private var options: [String: String] = [:]
    private var flags: Set<String> = []

    /// - Parameters:
    ///   - options: the options that take a value, without dashes
    ///   - flags: the ones that don't
    public init(_ words: [String], options known: Set<String> = [], flags knownFlags: Set<String> = []) throws {
        var rest = words[...]
        while let word = rest.popFirst() {
            guard word.hasPrefix("--") else {
                positional.append(word)
                continue
            }
            let parts = word.dropFirst(2).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(
                String.init)
            let name = parts[0]
            if knownFlags.contains(name), parts.count == 1 {
                flags.insert(name)
            } else if known.contains(name) {
                guard let value = parts.count == 2 ? parts[1] : rest.popFirst() else {
                    throw PackError("--\(name) needs a value")
                }
                options[name] = value
            } else {
                throw PackError("unknown option --\(name)")
            }
        }
    }

    public subscript(_ option: String) -> String? { options[option] }
    public func has(_ flag: String) -> Bool { flags.contains(flag) }

    public func require(_ index: Int, _ what: String) throws -> String {
        guard positional.indices.contains(index) else { throw PackError("missing \(what)") }
        return positional[index]
    }

    public func number(_ option: String) throws -> Double? {
        guard let text = options[option] else { return nil }
        guard let value = Double(text) else { throw PackError("--\(option) is not a number: \(text)") }
        return value
    }
}
