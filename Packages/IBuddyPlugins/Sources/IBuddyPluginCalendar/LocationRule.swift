internal import Foundation

/// Meeting details don't reach the model or the card from a location.
///
/// Teams and Zoom invitations put the meeting link, a dial-in number, a meeting id or a passcode in the location.
enum LocationRule {
    /// The words that mark a passcode, compared as whole words, ignoring case and accents.
    ///
    /// The app ships in English and its owner's phone is in Portuguese, so these two languages are what invitations
    /// will hold. A new language adds its words here.
    private static let keywords: [String] = [
        "passcode", "password", "pwd", "pin", "meeting id", "access code", "conference id",
        "senha", "codigo de acesso", "id da reuniao", "codigo da reuniao",
    ]

    private static let schemePrefixes = ["tel:", "sip:", "facetime:"]

    /// What to show for `location`: `location` itself, or `nil` when it is empty, or `onlineMeeting` when it
    /// holds meeting details.
    static func display(_ location: String?, onlineMeeting: String) -> String? {
        guard let location else { return nil }
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return holdsMeetingDetails(trimmed) ? onlineMeeting : trimmed
    }

    static func holdsMeetingDetails(_ text: String) -> Bool {
        hasScheme(text) || hasLinkOrPhone(text) || hasLongDigitRun(text) || hasKeyword(text)
    }

    private static func hasScheme(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if schemePrefixes.contains(where: lowered.hasPrefix) { return true }
        return text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
    }

    /// A link or email address, or a phone number.
    ///
    /// A number the detector reads as a phone number counts only when it has nine or more digits, or starts with
    /// "+". A Brazilian postal code ("01310-100") looks like a local phone number to the detector, and an address
    /// must keep it.
    private static func hasLinkOrPhone(_ text: String) -> Bool {
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber]
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return true }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, options: [], range: range).contains { match in
            guard match.resultType == .phoneNumber, let matchRange = Range(match.range, in: text) else { return true }
            let number = text[matchRange]
            let digits = number.unicodeScalars.filter { $0.properties.generalCategory == .decimalNumber }.count
            return digits >= 9 || number.hasPrefix("+")
        }
    }

    /// Nine or more digits in a row, counted across spaces, dots and dashes.
    private static func hasLongDigitRun(_ text: String) -> Bool {
        var run = 0
        for character in text {
            if character.isWholeNumber,
                character.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .decimalNumber })
            {
                run += 1
                if run >= 9 { return true }
            } else if character == " " || character == "." || character == "-" || character == "\u{2010}" {
                continue
            } else {
                run = 0
            }
        }
        return false
    }

    private static func hasKeyword(_ text: String) -> Bool {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return keywords.contains { keyword in
            let pattern =
                "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: keyword) + "(?![\\p{L}\\p{N}])"
            return folded.range(of: pattern, options: .regularExpression) != nil
        }
    }
}
