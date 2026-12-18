public import Foundation

/// Joins dictated text into a draft.
///
/// It is a pure function so the many spacing cases are checked without any UI.
public enum DictationInsertion {
    /// The draft after an insert, and where the cursor goes.
    public struct Result: Sendable, Hashable {
        /// The new draft.
        public let text: String
        /// The position just after the inserted text, in ``text``.
        public let cursor: String.Index
    }

    /// Languages written without spaces between words.
    private static let spacelessLanguages: Set<String> = ["ja", "zh", "yue", "th", "lo", "km", "my"]

    /// Inserts `insert` into `text`, replacing `range`.
    ///
    /// A space goes before the insert unless the character before it is whitespace, an opening bracket or
    /// quote, or there is none, and after it if the next character is a letter or digit. Languages written
    /// without spaces get none. The insert's own capitalization and punctuation are kept.
    ///
    /// - Parameters:
    ///   - text: The draft.
    ///   - range: The selection, or an empty range at the cursor.
    ///   - insert: What was dictated.
    ///   - locale: The language that was dictated.
    /// - Returns: The new text, and the cursor just after the insert.
    public static func join(text: String, range: Range<String.Index>, insert: String, locale: Locale) -> Result {
        let before = String(text[..<range.lowerBound])
        let after = String(text[range.upperBound...])
        guard !insert.isEmpty else {
            let joined = before + after
            return Result(text: joined, cursor: joined.index(joined.startIndex, offsetBy: before.count))
        }
        let spaces = !spacelessLanguages.contains(locale.language.languageCode?.identifier ?? "")
        var lead = ""
        var trail = ""
        if spaces {
            if let last = before.last, !last.isWhitespace, !isOpening(last), insert.first?.isWhitespace == false {
                lead = " "
            }
            if let next = after.first, next.isLetter || next.isNumber, insert.last?.isWhitespace == false {
                trail = " "
            }
        }
        let head = before + lead + insert
        let joined = head + trail + after
        return Result(text: joined, cursor: joined.index(joined.startIndex, offsetBy: head.count))
    }

    /// The text with `insert` added at its end.
    public static func append(_ insert: String, to text: String, locale: Locale) -> Result {
        join(text: text, range: text.endIndex..<text.endIndex, insert: insert, locale: locale)
    }

    private static func isOpening(_ character: Character) -> Bool {
        if "\"'¿¡".contains(character) { return true }
        guard let category = character.unicodeScalars.first?.properties.generalCategory else { return false }
        return category == .openPunctuation || category == .initialPunctuation
    }
}
