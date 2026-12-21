public import Foundation
internal import SwiftUI

/// Finds the Markdown syntax worth coloring in a text, and styles it.
///
/// The styling is light: it changes only font weight and color, never size, from the design system's tokens, so the
/// text keeps its layout and scales with Dynamic Type. Headings and `**bold**` are bold; list and checkbox markers,
/// `#tags` and links are tinted; code is in the secondary color. Everything is a pure function of the text.
public enum MarkdownSyntaxStyler {
    /// What a span of the text is.
    public enum Role: Sendable, Hashable, CaseIterable {
        /// A heading line: bold.
        case heading
        /// `**bold**` text: bold.
        case bold
        /// A list marker or a checkbox: tinted.
        case marker
        /// A `#tag`: tinted.
        case tag
        /// A link: tinted.
        case link
        /// Inline code, or a line of a fenced code block: the secondary color.
        case code
    }

    /// One styled stretch of the text.
    public struct Span: Sendable, Hashable {
        /// The characters it covers, by offset in the text (grapheme clusters, as `AttributedString` counts them).
        public let range: Range<Int>
        /// What it is.
        public let role: Role

        /// Creates a span.
        public init(_ range: Range<Int>, _ role: Role) {
            self.range = range
            self.role = role
        }
    }

    // MARK: Finding

    /// The spans of `text`, in the order they are applied: where two overlap, the later one wins for the attribute it
    /// sets (bold roles set the font, the others the color).
    public static func spans(in text: String) -> [Span] {
        var result: [Span] = []
        let patterns = Patterns()
        var inFence = false
        var offset = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            defer { offset += line.count + 1 }
            let characters = Array(line)
            let fence = line.drop { $0 == " " }.hasPrefix("```") || line.drop { $0 == " " }.hasPrefix("~~~")
            if fence || inFence {
                if !characters.isEmpty { result.append(Span(offset..<offset + characters.count, .code)) }
                if fence { inFence.toggle() }
                continue
            }
            result += lineSpans(line, characters: characters, at: offset, patterns)
        }
        return result
    }

    private static func lineSpans(
        _ line: Substring, characters: [Character], at offset: Int, _ patterns: Patterns
    ) -> [Span] {
        var result: [Span] = []
        func add(_ range: Range<Int>) -> Range<Int> { offset + range.lowerBound..<offset + range.upperBound }
        func addMatches(_ regex: Regex<Substring>, _ role: Role, where keep: (Range<Int>) -> Bool = { _ in true }) {
            for match in line.matches(of: regex) {
                let lower = line.distance(from: line.startIndex, to: match.range.lowerBound)
                let upper = line.distance(from: line.startIndex, to: match.range.upperBound)
                if keep(add(lower..<upper)) { result.append(Span(add(lower..<upper), role)) }
            }
        }
        // A heading: up to three spaces, one to six #, then a space. The whole line is bold, its #s are tinted.
        let indent = characters.prefix { $0 == " " }.count
        let hashes = characters.dropFirst(indent).prefix { $0 == "#" }.count
        if indent <= 3, (1...6).contains(hashes),
            characters.count == indent + hashes || characters[indent + hashes] == " "
        {
            result.append(Span(add(0..<characters.count), .heading))
            result.append(Span(add(indent..<indent + hashes), .marker))
        } else if let list = listMarker(in: characters) {
            result.append(Span(add(list.marker), .marker))
            if let box = list.box { result.append(Span(add(box), .marker)) }
        }
        for tag in tags(in: characters) { result.append(Span(add(tag), .tag)) }
        addMatches(patterns.boldStars, .bold)
        addMatches(patterns.boldUnderscores, .bold)
        addMatches(patterns.link, .link)
        addMatches(patterns.wikiLink, .link)
        // A bare address inside a link written out is already part of that link.
        let linked = result.filter { $0.role == .link }.map(\.range)
        addMatches(patterns.url, .link) { range in !linked.contains { $0.contains(range.lowerBound) } }
        addMatches(patterns.code, .code)
        return result
    }

    /// The marker of a list item (`-`, `*`, `+`, `1.`, `1)`) and its checkbox (`[ ]`, `[x]`), by character offset.
    private static func listMarker(in characters: [Character]) -> (marker: Range<Int>, box: Range<Int>?)? {
        var index = characters.prefix { $0 == " " || $0 == "\t" }.count
        let start = index
        if index < characters.count, "-*+".contains(characters[index]) {
            index += 1
        } else {
            let digits = characters.dropFirst(index).prefix { $0.isASCII && $0.isNumber }.count
            guard (1...9).contains(digits), index + digits < characters.count,
                characters[index + digits] == "." || characters[index + digits] == ")"
            else { return nil }
            index += digits + 1
        }
        guard index == characters.count || characters[index] == " " else { return nil }
        let marker = start..<index
        // `[ ]`, `[x]` or `[X]` after the marker and a space, then a space or the end of the line.
        let box = index + 1
        if box + 2 < characters.count + 0, characters[index] == " ", characters[box] == "[",
            " xX".contains(characters[box + 1]), characters[box + 2] == "]",
            box + 3 == characters.count || characters[box + 3] == " "
        {
            return (marker, box..<box + 3)
        }
        return (marker, nil)
    }

    /// The `#tags` of a line: a `#` that starts the line or follows a space or punctuation (not a letter, digit,
    /// `_`, `/`, `&` or another `#`), then letters, digits, `_`, `/` or `-`, with at least one letter.
    private static func tags(in characters: [Character]) -> [Range<Int>] {
        func isBody(_ character: Character) -> Bool {
            character.isLetter || character.isNumber || "_/-".contains(character)
        }
        var found: [Range<Int>] = []
        var index = 0
        while index < characters.count {
            guard characters[index] == "#" else {
                index += 1
                continue
            }
            let before = index > 0 ? characters[index - 1] : nil
            let starts = before.map { !($0.isLetter || $0.isNumber || "_/&#".contains($0)) } ?? true
            var end = index + 1
            while end < characters.count, isBody(characters[end]) { end += 1 }
            if starts, characters[(index + 1)..<end].contains(where: \.isLetter) { found.append(index..<end) }
            index = max(end, index + 1)
        }
        return found
    }

    /// The patterns of one pass, built once per text (`Regex` isn't `Sendable`, so they can't be shared).
    private struct Patterns {
        let boldStars = /\*\*[^*\n]+\*\*/
        let boldUnderscores = /__[^_\n]+__/
        let link = /!?\[[^\]\n]*\]\([^)\n]*\)/
        let wikiLink = /!?\[\[[^\]\n]+\]\]/
        let url = /https?:\/\/[^\s)>\]]*[^\s)>\].,;:!?'"]/
        let code = /`[^`\n]+`/
    }

    // MARK: Styling

    /// The bold, monospaced body font: the editor's own font in a bold weight, the same size.
    static var boldFont: Font { Font.body.monospaced().weight(.bold) }

    /// `text` with the syntax styled, over a clean slate: any font or color it carried (pasted from a web page, say)
    /// is dropped first.
    public static func styled(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        style(&result)
        return result
    }

    /// Styles `text` in place: drops every font and color it has, then sets the ones the syntax calls for.
    public static func style(_ text: inout AttributedString) {
        text.font = nil
        text.foregroundColor = nil
        let plain = String(text.characters)
        var cursor = text.startIndex
        var position = 0
        // Spans arrive roughly in order, but a later role may sit before an earlier one: walk from the nearest start.
        for span in spans(in: plain) {
            if span.range.lowerBound < position {
                cursor = text.startIndex
                position = 0
            }
            cursor = text.characters.index(cursor, offsetBy: span.range.lowerBound - position)
            position = span.range.lowerBound
            let end = text.characters.index(cursor, offsetBy: span.range.count)
            switch span.role {
            case .heading, .bold: text[cursor..<end].font = boldFont
            case .marker, .tag, .link: text[cursor..<end].foregroundColor = IBColor.brandTint
            case .code: text[cursor..<end].foregroundColor = Color.secondary
            }
        }
    }
}
