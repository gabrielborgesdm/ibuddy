internal import Foundation

/// Makes text that came from a model, a note or a message safe to show as it is written.
public enum IBVisibleText {
    /// `text` with what can't be seen or can mislead made visible.
    ///
    /// Control characters, bidirectional overrides and isolates, and zero-width characters show as `⟨U+202E⟩`, so text
    /// that was written to read differently from how it is stored can't hide what it is. A tab stays a tab.
    ///
    /// - Parameters:
    ///   - text: The text to show.
    ///   - keepingLineBreaks: Whether line feeds stay line breaks, for a block of several lines. A single line shows
    ///     them as `⟨U+000A⟩`.
    /// - Returns: The text, with what is hidden shown.
    public static func escaping(_ text: String, keepingLineBreaks: Bool = false) -> String {
        var result = String.UnicodeScalarView()
        func hide(_ scalar: Unicode.Scalar) {
            result.append(contentsOf: String(format: "\u{27E8}U+%04X\u{27E9}", scalar.value).unicodeScalars)
        }
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x09: result.append(scalar)
            case 0x0A where keepingLineBreaks, 0x0D where keepingLineBreaks: result.append(scalar)
            case 0x061C, 0x200B, 0x200E, 0x200F, 0x2028, 0x2029, 0x2060, 0xFEFF, 0x202A...0x202E, 0x2066...0x2069:
                hide(scalar)
            default:
                if scalar.properties.generalCategory == .control { hide(scalar) } else { result.append(scalar) }
            }
        }
        return String(result)
    }
}
