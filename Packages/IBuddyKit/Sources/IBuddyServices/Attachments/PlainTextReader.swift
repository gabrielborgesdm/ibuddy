internal import Foundation
internal import IBuddyCore

/// Reads text files: UTF-8 first, then the encoding the bytes look like.
enum PlainTextReader {
    static func read(_ data: Data) throws -> ExtractedDocument {
        let text = try decode(data)
        return ExtractedDocument(text: text, summary: ExtractionSummary(characters: text.count))
    }

    static func decode(_ data: Data) throws -> String {
        // A byte order mark names UTF-16 outright.
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            if let text = String(data: data, encoding: .utf16) { return strippingBOM(text) }
        }
        // Without one, a NUL byte means this isn't text in any ASCII-compatible encoding.
        if data.prefix(8_192).contains(0) { throw DocumentExtractionError.binary }
        if let text = String(data: data, encoding: .utf8) { return strippingBOM(text) }
        var converted: NSString?
        var lossy = ObjCBool(false)
        let encoding = NSString.stringEncoding(
            for: data,
            encodingOptions: [.suggestedEncodingsKey: [String.Encoding.windowsCP1252.rawValue]],
            convertedString: &converted,
            usedLossyConversion: &lossy)
        if encoding != 0, !lossy.boolValue, let converted { return strippingBOM(converted as String) }
        if let text = String(data: data, encoding: .windowsCP1252) { return text }
        throw DocumentExtractionError.binary
    }

    private static func strippingBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}

/// Reads RTF into plain text with a small in-house parser, so Services need no UI framework.
///
/// It keeps paragraphs, line breaks, tabs, escaped and Unicode characters, and skips the groups that hold fonts,
/// colours, styles, document information and pictures.
enum RTFTextReader {
    private static let skippedDestinations: Set<String> = [
        "fonttbl", "colortbl", "stylesheet", "info", "pict", "header", "footer", "headerl", "headerr", "footerl",
        "footerr", "generator", "listtable", "listoverridetable", "revtbl", "rsidtbl", "themedata", "datastore",
        "xmlnstbl", "latentstyles", "fldinst", "object", "private",
    ]

    /// Control words that stand for one character or a break.
    private static let replacements: [String: String] = [
        "par": "\n", "line": "\n", "sect": "\n", "page": "\n", "tab": "\t", "emdash": "\u{2014}",
        "endash": "\u{2013}", "lquote": "\u{2018}", "rquote": "\u{2019}", "ldblquote": "\u{201C}",
        "rdblquote": "\u{201D}", "bullet": "\u{2022}",
    ]

    static func read(_ data: Data) throws -> ExtractedDocument {
        guard data.starts(with: Array("{\\rtf".utf8)) else { throw DocumentExtractionError.unreadable }
        var parser = Parser(bytes: [UInt8](data))
        parser.run()
        let result = parser.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return ExtractedDocument(text: result, summary: ExtractionSummary(characters: result.count))
    }

    /// A control word such as `\\par` or `\\u8212`, and where the text after it starts.
    private struct ControlWord {
        let name: String
        let parameter: Int?
        let next: Int
    }

    private struct Parser {
        let bytes: [UInt8]
        var text = ""
        var index = 0
        // Whether each open group is being skipped, and how many characters follow a \uN before the next one.
        var skipping: [Bool] = [false]
        var unicodeSkip = 1
        var pendingSkip = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        private var isSkipping: Bool { skipping.last != false }

        mutating func run() {
            while index < bytes.count {
                let byte = bytes[index]
                switch byte {
                case 123: openGroup()  // {
                case 125:  // }
                    if skipping.count > 1 { skipping.removeLast() }
                    index += 1
                case 92: escape()  // backslash
                case 10, 13: index += 1  // line breaks in the file are not part of the text
                default:
                    index += 1
                    if !isSkipping { appendCharacter(byte) }
                }
            }
        }

        private static func isLetter(_ byte: UInt8) -> Bool {
            (byte >= 97 && byte <= 122) || (byte >= 65 && byte <= 90)
        }

        private func word(at start: Int) -> ControlWord {
            var cursor = start
            var name = ""
            while cursor < bytes.count, Self.isLetter(bytes[cursor]) {
                name.append(Character(UnicodeScalar(bytes[cursor])))
                cursor += 1
            }
            var number = ""
            if cursor < bytes.count, bytes[cursor] == 45 {
                number.append("-")
                cursor += 1
            }
            while cursor < bytes.count, bytes[cursor] >= 48, bytes[cursor] <= 57 {
                number.append(Character(UnicodeScalar(bytes[cursor])))
                cursor += 1
            }
            if cursor < bytes.count, bytes[cursor] == 32 { cursor += 1 }  // the delimiter belongs to the word
            return ControlWord(name: name, parameter: Int(number), next: cursor)
        }

        /// A group that starts with \\* or a destination word is skipped as a whole.
        private mutating func openGroup() {
            skipping.append(skipping.last ?? false)
            index += 1
            if index + 1 < bytes.count, bytes[index] == 92, bytes[index + 1] == 42 {
                skipping[skipping.count - 1] = true
            } else if index < bytes.count, bytes[index] == 92,
                RTFTextReader.skippedDestinations.contains(word(at: index + 1).name)
            {
                skipping[skipping.count - 1] = true
            }
        }

        private mutating func escape() {
            index += 1
            guard index < bytes.count else { return }
            let next = bytes[index]
            if Self.isLetter(next) {
                let control = word(at: index)
                index = control.next
                if !isSkipping { apply(control) }
            } else {
                index += 1
                if !isSkipping { symbol(next) }
            }
        }

        private mutating func apply(_ control: ControlWord) {
            if let replacement = RTFTextReader.replacements[control.name] {
                text += replacement
            } else if control.name == "uc" {
                unicodeSkip = control.parameter ?? 1
            } else if control.name == "u", let value = control.parameter {
                let scalar = UInt32(truncatingIfNeeded: value < 0 ? value + 65_536 : value)
                if let unicode = UnicodeScalar(scalar) { text.unicodeScalars.append(unicode) }
                pendingSkip = unicodeSkip
            }
        }

        private mutating func symbol(_ next: UInt8) {
            switch next {
            case 39: hexCharacter()  // \\'hh
            case 126: text += "\u{00A0}"
            case 123, 125, 92: text.unicodeScalars.append(UnicodeScalar(next))
            default: break
            }
        }

        private mutating func hexCharacter() {
            guard index + 1 < bytes.count, let hex = String(bytes: bytes[index..<(index + 2)], encoding: .ascii),
                let value = UInt8(hex, radix: 16)
            else { return }
            index += 2
            if pendingSkip > 0 {
                pendingSkip -= 1
            } else if let decoded = String(data: Data([value]), encoding: .windowsCP1252) {
                text += decoded
            }
        }

        private mutating func appendCharacter(_ byte: UInt8) {
            if pendingSkip > 0 {
                pendingSkip -= 1
            } else {
                text.unicodeScalars.append(UnicodeScalar(byte))
            }
        }
    }
}
