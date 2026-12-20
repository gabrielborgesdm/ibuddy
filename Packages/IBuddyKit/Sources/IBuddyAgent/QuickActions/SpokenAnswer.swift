internal import Foundation

/// An answer made fit to be read aloud, the way Siri shows and speaks it.
///
/// Siri reads a link's address out character by character, so an answer that cites web pages loses its
/// links: a citation right after the text it backs, `([apple.com](https://…))`, goes entirely, any other
/// markdown link keeps only its text, and a bare address goes too. The rest of the markdown is left alone.
public enum SpokenAnswer {
    /// `answer` without links or addresses.
    public static func plain(_ answer: String) -> String {
        answer
            .replacing(citation, with: "")
            .replacing(link) { String($0.output.label) }
            .replacing(address, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A parenthesized link right after the cited text, with the space before it.
    private static var citation: Regex<Substring> { /[ \t]*\(\[[^\[\]\n]+\]\([^\s()]+\)\)/ }

    /// A markdown link, whose text is kept.
    private static var link: Regex<(Substring, label: Substring)> { /\[(?<label>[^\[\]\n]+)\]\([^\s()]+\)/ }

    /// A bare web address, with the space before it, but not the punctuation that ends its sentence.
    private static var address: Regex<Substring> { /[ \t]*(?:https?:\/\/|www\.)[^\s]*?(?=[.,;:!?)]*(?:\s|$))/ }
}
