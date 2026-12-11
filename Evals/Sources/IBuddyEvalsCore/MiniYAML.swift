internal import Foundation

/// A value in a scenario file.
public enum YAMLValue: Sendable, Hashable {
    case scalar(String)
    case list([String])
    case map([String: Self])
}

/// Why a scenario file couldn't be read.
public struct ScenarioError: Error, Sendable, Hashable, CustomStringConvertible {
    public let file: String
    public let message: String

    public var description: String { "\(file): \(message)" }
}

/// Reads the small subset of YAML that scenario files use, so the runner needs no dependency.
///
/// Supported: `key: value`, quoted values, inline lists (`[a, "b c"]`), block lists (`- item`), one level of
/// nested mapping (`expect:` followed by indented `key: value` lines), and `#` comment lines.
public enum MiniYAML {
    /// Parses `text` into its top-level mapping.
    public static func parse(_ text: String, file: String = "scenario") throws -> [String: YAMLValue] {
        var root: [String: YAMLValue] = [:]
        let lines = text.components(separatedBy: .newlines).enumerated().filter { _, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }
        var index = 0
        while index < lines.count {
            let (number, line) = lines[index]
            index += 1
            guard indent(of: line) == 0 else {
                throw ScenarioError(file: file, message: "line \(number + 1): unexpected indentation")
            }
            let (key, rest) = try split(line, file: file, number: number)
            if !rest.isEmpty {
                root[key] = value(of: rest)
                continue
            }
            var block: [(Int, String)] = []
            while index < lines.count, indent(of: lines[index].element) > 0 {
                block.append((lines[index].offset, lines[index].element))
                index += 1
            }
            root[key] = try nested(block, file: file)
        }
        return root
    }

    // MARK: Pieces

    private static func nested(_ block: [(Int, String)], file: String) throws -> YAMLValue {
        if block.allSatisfy({ $0.1.trimmingCharacters(in: .whitespaces).hasPrefix("- ") }), !block.isEmpty {
            return .list(
                block.map { unquote($0.1.trimmingCharacters(in: .whitespaces).dropFirst(2).description) })
        }
        var map: [String: YAMLValue] = [:]
        for (number, line) in block {
            let (key, rest) = try split(line.trimmingCharacters(in: .whitespaces), file: file, number: number)
            map[key] = value(of: rest)
        }
        return .map(map)
    }

    private static func split(_ line: String, file: String, number: Int) throws -> (String, String) {
        guard let colon = line.firstIndex(of: ":") else {
            throw ScenarioError(file: file, message: "line \(number + 1): expected `key: value`")
        }
        let key = line[..<colon].trimmingCharacters(in: .whitespaces)
        let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return (key, rest)
    }

    private static func value(of text: String) -> YAMLValue {
        guard text.hasPrefix("["), text.hasSuffix("]") else { return .scalar(unquote(text)) }
        return .list(items(in: String(text.dropFirst().dropLast())))
    }

    /// Splits `a, "b, c", d` on the commas that aren't inside quotes.
    private static func items(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        for character in text {
            if let open = quote {
                current.append(character)
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
                current.append(character)
            } else if character == "," {
                result.append(unquote(current))
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { result.append(unquote(current)) }
        return result
    }

    private static func unquote(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, let first = trimmed.first, first == trimmed.last, first == "\"" || first == "'"
        else { return trimmed }
        return String(trimmed.dropFirst().dropLast())
    }

    private static func indent(of line: String) -> Int {
        line.prefix { $0 == " " }.count
    }
}
