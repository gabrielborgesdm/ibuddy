internal import Foundation

/// A note's bytes as text, with how it was written so a change can keep it: Windows line endings and a byte order mark.
///
/// The text itself uses `\n` only.
struct NoteText: Equatable {
    var text: String
    var usesCRLF = false
    var hasBOM = false

    /// Reads UTF-8 text.
    ///
    /// A missing file (`nil`) is an empty note. Anything that isn't UTF-8 is `nil`.
    init?(_ data: Data?) {
        guard var bytes = data else {
            text = ""
            return
        }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            hasBOM = true
            bytes = Data(bytes.dropFirst(3))
        }
        guard let decoded = String(data: bytes, encoding: .utf8) else { return nil }
        usesCRLF = decoded.contains("\r\n")
        text = usesCRLF ? decoded.replacingOccurrences(of: "\r\n", with: "\n") : decoded
    }

    /// The bytes of `text` written the way the note was.
    func encoded(_ newText: String) -> Data {
        var out = usesCRLF ? newText.replacingOccurrences(of: "\n", with: "\r\n") : newText
        if hasBOM { out = "\u{FEFF}" + out }
        return Data(out.utf8)
    }
}

/// Why a passage couldn't be changed.
enum NoteEditError: Error, Equatable {
    case empty
    case notFound
    case multiple(Int)
    /// An empty replacement for part of a line.
    case partialRemoval
}

/// Changes to a note's text, as pure functions of the text (`\n` line endings).
///
/// Insertions never touch what is already there: they add lines and nothing else.
enum NoteEditor {
    // SAFETY: compiled regex literals are immutable after they are made and are only ever matched against, never
    // changed; the compiler can't see that `Regex` is safe to share between threads, so they are marked here.
    nonisolated(unsafe) private static let headingPattern = #/^(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$/#
    nonisolated(unsafe) private static let listPattern = #/^\s*(?:[-*+]|\d+[.)])\s+/#

    // MARK: Adding

    /// `addition` added to `text`, at its end or in the section under `heading`.
    ///
    /// A section ends before the next heading of the same or a higher level. A missing heading is added at the end of
    /// the note, with the addition under it.
    ///
    /// The result ends with a newline.
    static func appending(_ addition: String, to text: String, under heading: String? = nil) -> String {
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        var block = addition.trimmingCharacters(in: .newlines).components(separatedBy: "\n")
        let wanted = heading.flatMap(parseHeading)
        var position: Int
        if let wanted, let found = findHeading(wanted.name, in: lines) {
            let end = sectionEnd(after: found, in: lines)
            position = (lastContentLine(in: (found.index + 1)..<end, of: lines) ?? found.index) + 1
        } else {
            position = (lastContentLine(in: 0..<lines.count, of: lines) ?? -1) + 1
            if let wanted {
                block = [String(repeating: "#", count: wanted.level) + " " + wanted.name, ""] + block
            }
        }
        if position > 0 {
            let continuesList =
                lines[position - 1].firstMatch(of: listPattern) != nil && block[0].firstMatch(of: listPattern) != nil
            if !continuesList { block.insert("", at: 0) }
        }
        lines.insert(contentsOf: block, at: position)
        return lines.joined(separator: "\n") + "\n"
    }

    /// A heading as a person or a model writes it: with or without the `#`s.
    ///
    /// Without them it is level 2.
    private static func parseHeading(_ text: String) -> (level: Int, name: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let match = trimmed.wholeMatch(of: headingPattern) {
            return (match.1.count, String(match.2).trimmingCharacters(in: .whitespaces))
        }
        return trimmed.isEmpty ? nil : (2, trimmed)
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// A heading of a note: its line, level and name.
    private struct Heading {
        let index: Int
        let level: Int
        let name: String
    }

    /// The headings of `lines` outside code fences and the front matter, with their line and level.
    private static func headings(in lines: [String]) -> [Heading] {
        var result: [Heading] = []
        var fence: String?
        var index = 0
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
            let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        {
            index = close + 1
        }
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
            } else if let match = lines[index].wholeMatch(of: headingPattern) {
                result.append(
                    Heading(
                        index: index, level: match.1.count,
                        name: String(match.2).trimmingCharacters(in: .whitespaces)))
            }
            index += 1
        }
        return result
    }

    private static func findHeading(_ name: String, in lines: [String]) -> (index: Int, level: Int)? {
        let wanted = fold(name)
        return headings(in: lines).first { fold($0.name) == wanted }.map { ($0.index, $0.level) }
    }

    private static func sectionEnd(after heading: (index: Int, level: Int), in lines: [String]) -> Int {
        headings(in: lines).first { $0.index > heading.index && $0.level <= heading.level }?.index ?? lines.count
    }

    private static func lastContentLine(in range: Range<Int>, of lines: [String]) -> Int? {
        range.reversed().first { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
    }

    // MARK: Changing

    /// `text` with the one place `find` occurs replaced by `replacement`.
    ///
    /// The text matches however its accents are encoded, and the replacement is written the way the note wrote
    /// them. An empty replacement removes the line `find` is, and only a whole line.
    static func replacing(_ find: String, with replacement: String, in text: String) throws -> String {
        let find = find.replacingOccurrences(of: "\r\n", with: "\n")
        let replacement = replacement.replacingOccurrences(of: "\r\n", with: "\n")
        guard !find.isEmpty else { throw NoteEditError.empty }
        let found = text.ranges(of: find)
        guard !found.isEmpty else { throw NoteEditError.notFound }
        guard found.count == 1, let range = found.first else { throw NoteEditError.multiple(found.count) }
        var result = text
        if replacement.isEmpty {
            let atLineStart = range.lowerBound == text.startIndex || text[text.index(before: range.lowerBound)] == "\n"
            let atLineEnd = range.upperBound == text.endIndex || text[range.upperBound] == "\n"
            guard atLineStart, atLineEnd else { throw NoteEditError.partialRemoval }
            var removal = range
            if range.upperBound < text.endIndex {
                removal = range.lowerBound..<text.index(after: range.upperBound)
            } else if range.lowerBound > text.startIndex {
                removal = text.index(before: range.lowerBound)..<range.upperBound
            }
            result.removeSubrange(removal)
            return result
        }
        let matched = String(text[range])
        let decomposed =
            matched.decomposedStringWithCanonicalMapping == matched
            && matched.precomposedStringWithCanonicalMapping != matched
        result.replaceSubrange(
            range, with: decomposed ? replacement.decomposedStringWithCanonicalMapping : replacement)
        return result
    }

    /// How many times `find` occurs in `text`.
    static func occurrences(of find: String, in text: String) -> Int {
        let find = find.replacingOccurrences(of: "\r\n", with: "\n")
        return find.isEmpty ? 0 : text.ranges(of: find).count
    }
}
