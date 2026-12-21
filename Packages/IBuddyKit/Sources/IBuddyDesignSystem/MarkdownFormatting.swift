public import Foundation

/// What the Markdown editor's toolbar can insert.
public enum MarkdownFormat: String, Sendable, Hashable, CaseIterable {
    case heading, bold, italic, list, checkbox, link
}

/// One change to a text: replace `range` with `replacement`, then select `selection` (in the new text).
public struct MarkdownEdit: Sendable, Hashable {
    /// The range of the old text that is replaced.
    public let range: NSRange
    /// The new text for `range`.
    public let replacement: String
    /// The selection after the edit, in the new text.
    public let selection: NSRange
}

/// The plain Markdown the toolbar inserts, as pure functions of the text and the selection.
///
/// Each result is one replacement, so a view applies it as one undoable step.
public enum MarkdownFormatting {
    /// The edit `format` makes to `text` with `selection` selected.
    ///
    /// - Wrapping (bold, italic): the selection gets its marks, an empty selection gets a pair with the cursor between
    ///   them, and a selection that already has them loses them.
    /// - A link: the selection becomes `[text](url)` with `url` selected, ready to be typed over.
    /// - Line formats (heading, list, checkbox): every line the selection touches. The cursor ends after the last line.
    public static func edit(_ format: MarkdownFormat, in text: String, selection: NSRange) -> MarkdownEdit {
        let ns = text as NSString
        let selection = clamp(selection, to: ns.length)
        switch format {
        case .bold: return wrap(ns, selection, mark: "**")
        case .italic: return wrap(ns, selection, mark: "*")
        case .link: return link(ns, selection)
        case .heading: return lines(ns, selection) { heading($0) }
        case .list: return lines(ns, selection) { list($0) }
        case .checkbox: return lines(ns, selection) { checkbox($0) }
        }
    }

    // MARK: Wrapping

    private static func wrap(_ ns: NSString, _ selection: NSRange, mark: String) -> MarkdownEdit {
        let length = (mark as NSString).length
        let selected = ns.substring(with: selection)
        // Already wrapped, with the marks inside the selection: take them off.
        if selected.count >= mark.count * 2 + 1, selected.hasPrefix(mark), selected.hasSuffix(mark),
            !(mark == "*" && (selected.hasPrefix("**") && selected.hasSuffix("**")))
        {
            let inner = (selected as NSString).substring(
                with: NSRange(location: length, length: selected.utf16.count - 2 * length))
            return MarkdownEdit(
                range: selection, replacement: inner,
                selection: NSRange(location: selection.location + (inner as NSString).length, length: 0))
        }
        let replacement = mark + selected + mark
        let cursor =
            selection.length == 0 ? selection.location + length : selection.location + (replacement as NSString).length
        return MarkdownEdit(range: selection, replacement: replacement, selection: NSRange(location: cursor, length: 0))
    }

    private static func link(_ ns: NSString, _ selection: NSRange) -> MarkdownEdit {
        let selected = ns.substring(with: selection)
        let placeholder = "url"
        let replacement = "[" + selected + "](" + placeholder + ")"
        let location = selection.location + 1 + (selected as NSString).length + 2
        return MarkdownEdit(
            range: selection, replacement: replacement,
            selection: NSRange(location: location, length: (placeholder as NSString).length))
    }

    // MARK: Lines

    private static func lines(_ ns: NSString, _ selection: NSRange, _ change: (String) -> String) -> MarkdownEdit {
        // The lines the selection touches; a selection that ends at the start of a line doesn't touch it.
        var end = selection.location + selection.length
        if selection.length > 0, end > 0, ns.character(at: end - 1) == 0x0A { end -= 1 }
        let block = ns.lineRange(for: NSRange(location: selection.location, length: max(0, end - selection.location)))
        var content = ns.substring(with: block)
        let hadNewline = content.hasSuffix("\n")
        if hadNewline { content.removeLast() }
        let changed = content.components(separatedBy: "\n").map(change).joined(separator: "\n")
        let replacement = changed + (hadNewline ? "\n" : "")
        let cursor = block.location + (changed as NSString).length
        return MarkdownEdit(range: block, replacement: replacement, selection: NSRange(location: cursor, length: 0))
    }

    private static func split(_ line: String) -> (indent: String, rest: String) {
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        return (indent, String(line.dropFirst(indent.count)))
    }

    /// No heading, then `#`, `##`, `###`, then none again.
    private static func heading(_ line: String) -> String {
        let (indent, rest) = split(line)
        let hashes = rest.prefix { $0 == "#" }.count
        if hashes > 0, rest.dropFirst(hashes).first == " " {
            let body = String(rest.dropFirst(hashes + 1))
            return hashes >= 3 ? indent + body : indent + String(repeating: "#", count: hashes + 1) + " " + body
        }
        return indent + "# " + rest
    }

    private static let taskMarkers = ["- [ ] ", "- [x] ", "- [X] "]

    private static func list(_ line: String) -> String {
        let (indent, rest) = split(line)
        if let marker = taskMarkers.first(where: rest.hasPrefix) { return indent + "- " + rest.dropFirst(marker.count) }
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") { return indent + rest.dropFirst(2) }
        return indent + "- " + rest
    }

    private static func checkbox(_ line: String) -> String {
        let (indent, rest) = split(line)
        if let marker = taskMarkers.first(where: rest.hasPrefix) { return indent + rest.dropFirst(marker.count) }
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") { return indent + "- [ ] " + rest.dropFirst(2) }
        return indent + "- [ ] " + rest
    }

    private static func clamp(_ range: NSRange, to length: Int) -> NSRange {
        let location = min(max(0, range.location), length)
        return NSRange(location: location, length: min(max(0, range.length), length - location))
    }
}

/// Reads Markdown for the editor.
public enum MarkdownSyntax {
    /// Formatted-view text: Obsidian embeds `![[name]]` become images that show as a placeholder with their name.
    public static func formatted(_ text: String) -> String {
        text.replacing(/!\[\[(?<name>[^\]\n|]+)(?:\|[^\]\n]*)?\]\]/) { match in
            let name = String(match.output.name)
            return "![\(name)](\(name.replacingOccurrences(of: " ", with: "%20")))"
        }
    }
}
