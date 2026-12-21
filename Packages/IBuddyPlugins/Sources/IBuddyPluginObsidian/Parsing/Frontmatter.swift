internal import Foundation

/// The properties block at the top of a note.
///
/// Only a subset of YAML is read: `key: value`, `key: [a, b]` and a key followed by `- item` lines. A block
/// that has anything else is not read at all: the whole of it stays part of the note's text, and the parse is
/// counted as a failure.
struct Frontmatter: Equatable {
    /// The properties in the order they were written.
    var properties: [(key: String, value: String)] = []
    /// The index of the first line after the block, or 0 when the note has none.
    var bodyStart = 0
    /// Whether the note started a properties block that couldn't be read.
    var failed = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.bodyStart == rhs.bodyStart && lhs.failed == rhs.failed
            && lhs.properties.map { "\($0.key)=\($0.value)" } == rhs.properties.map { "\($0.key)=\($0.value)" }
    }

    /// The value of the property `key`, ignoring case.
    func value(_ key: String) -> String? {
        properties.first { $0.key.lowercased() == key.lowercased() }?.value
    }

    /// The items of a list property, or the words of a scalar, with no `#`.
    func items(_ key: String) -> [String] {
        (value(key) ?? "").split(whereSeparator: { $0 == "," }).map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        }.filter { !$0.isEmpty }
    }

    /// Reads the block at the top of `lines`.
    static func parse(_ lines: [String]) -> Self {
        var result = Self()
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else { return result }
        var end: Int?
        for index in 1..<max(lines.count, 1) {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line == "---" || line == "..." {
                end = index
                break
            }
        }
        // A block that never ends is the start of the note's text, such as a horizontal rule.
        guard let end else {
            result.failed = true
            return result
        }
        var key: String?
        for line in lines[1..<end] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("- "), let key, let index = result.properties.lastIndex(where: { $0.key == key }) {
                let item = unquote(String(trimmed.dropFirst(2)))
                let old = result.properties[index].value
                result.properties[index].value = old.isEmpty ? item : old + "," + item
                continue
            }
            guard let colon = trimmed.firstIndex(of: ":") else {
                // Prose between two rules is a horizontal-rule pair, not properties.
                return Self(failed: true)
            }
            let name = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("[") && value.hasSuffix("]") {
                value = value.dropFirst().dropLast().split(separator: ",").map {
                    unquote($0.trimmingCharacters(in: .whitespaces))
                }.joined(separator: ",")
            } else {
                value = unquote(value)
            }
            key = name
            result.properties.append((name, value))
        }
        result.bodyStart = end + 1
        return result
    }

    private static func unquote(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }
}
