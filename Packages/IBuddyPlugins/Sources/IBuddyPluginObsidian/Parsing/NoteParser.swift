internal import Foundation
public import IBuddyPluginSDK

/// A link or an embed a note makes to something else in the vault, or to the web.
struct NoteReference: Equatable {
    enum Kind: Equatable {
        /// `![[target]]`.
        case embed
        /// `[[target]]` or `[[target|label]]`.
        case link
        /// `![alt](address)`.
        case image
    }

    var kind: Kind
    /// What the note wrote, before any `|label`: a name, a path, or an address for an image.
    var target: String
    /// The text the note shows for it.
    var label: String
    /// The block the reference is in, as an index into ``ParsedNote/blocks``.
    var blockIndex: Int
    /// The headings above it.
    var headingPath: [String]

    /// Whether the target is on the web.
    var isRemote: Bool { kind == .image && target.lowercased().hasPrefix("http") }
}

/// A note, read once, as blocks.
struct ParsedNote {
    var frontmatter = Frontmatter()
    /// The note's lines, with Windows line endings and comments removed, so a block's line numbers fit.
    var lines: [String] = []
    /// The same lines as the file has them, with comments in place: what a task's line is compared with.
    var rawLines: [String] = []
    var blocks: [Block] = []
    var references: [NoteReference] = []
    /// Tags from the properties and from the text, once each, in the order found.
    var tags: [String] = []
    /// The block each `^id` marks, as an index into ``blocks``.
    var blockIDs: [String: Int] = [:]
    var hadWindowsLineEndings = false
    /// How many `%%comments%%` were removed.
    var commentCount = 0

    /// The headings above block `index`, outermost first.
    func headingPath(at index: Int) -> [String] {
        var path: [(level: Int, text: String)] = []
        for block in blocks[...min(index, blocks.count - 1)] where block.kind == .heading {
            path.removeAll { $0.level >= block.level }
            path.append((block.level, block.text))
        }
        return path.map(\.text)
    }

    /// The blocks of the section called `name`: its heading and everything under it, up to the next heading of
    /// the same level or a higher one.
    ///
    /// `name` is a heading's text, or a path of headings joined with `>`. Case and accents are ignored.
    func blockRange(ofSection name: String) -> Range<Int>? {
        let wanted = name.split(separator: ">").map { Self.fold($0) }
        guard let last = wanted.last, !last.isEmpty else { return nil }
        for (index, block) in blocks.enumerated() where block.kind == .heading && Self.fold(block.text[...]) == last {
            if wanted.count > 1 {
                let path = headingPath(at: index).map { Self.fold($0[...]) }
                guard path.suffix(wanted.count) == wanted[...] else { continue }
            }
            var end = index + 1
            while end < blocks.count, !(blocks[end].kind == .heading && blocks[end].level <= block.level) { end += 1 }
            return index..<end
        }
        return nil
    }

    private static func fold(_ text: Substring) -> String {
        text.trimmingCharacters(in: .whitespaces).folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// Reads Obsidian's flavour of Markdown, line by line.
///
/// It is not a full Markdown parser. It finds the blocks that matter for search and for showing a note: the
/// properties, headings, paragraphs, lists and tasks, tables, fenced code, callouts, embedded files, and the
/// links between notes. The text of each block is for the model and the index: a link shows its label, an
/// embedded image becomes `[image: name]`, a highlight loses its marks, a `^block-id` is removed and kept aside.
enum NoteParser {
    static func parse(_ raw: String) -> ParsedNote {
        var note = ParsedNote()
        var text = raw
        if text.contains("\r\n") {
            note.hadWindowsLineEndings = true
            text = text.replacingOccurrences(of: "\r\n", with: "\n")
        }
        text = text.replacingOccurrences(of: "\r", with: "\n")
        var lines = text.components(separatedBy: "\n")
        note.rawLines = lines
        note.frontmatter = Frontmatter.parse(lines)
        note.commentCount = stripComments(&lines, from: note.frontmatter.bodyStart)
        note.lines = lines
        note.tags = note.frontmatter.items("tags")
        var builder = Builder(note: note)
        builder.run()
        var result = builder.note
        var seen = Set<String>()
        result.tags = result.tags.filter { seen.insert($0.lowercased()).inserted }
        return result
    }

    /// Removes `%%comments%%`, which may span lines, keeping every line in place.
    ///
    /// Returns how many there were.
    private static func stripComments(_ lines: inout [String], from start: Int) -> Int {
        var inComment = false
        var count = 0
        for index in start..<lines.count {
            var line = lines[index]
            // Fenced code keeps `%%`.
            if !inComment, line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { continue }
            while true {
                if inComment {
                    guard let close = line.range(of: "%%") else {
                        line = ""
                        break
                    }
                    line = String(line[close.upperBound...])
                    inComment = false
                    count += 1
                } else if let open = line.range(of: "%%") {
                    let rest = String(line[open.upperBound...])
                    if let close = rest.range(of: "%%") {
                        line = String(line[..<open.lowerBound]) + String(rest[close.upperBound...])
                        count += 1
                    } else {
                        line = String(line[..<open.lowerBound])
                        inComment = true
                    }
                } else {
                    break
                }
            }
            lines[index] = line
        }
        return count
    }
}

// MARK: Patterns

// SAFETY: a `Regex` is immutable once built and only read after that, but the standard library doesn't mark it
// `Sendable`, so each pattern below is `nonisolated(unsafe)`.
private enum Pattern {
    nonisolated(unsafe) static let embed = #/!\[\[([^\]]+)\]\]/#
    nonisolated(unsafe) static let wikilink = #/\[\[([^\]]+)\]\]/#
    nonisolated(unsafe) static let markdownImage = #/!\[([^\]]*)\]\(([^)]*)\)/#
    nonisolated(unsafe) static let highlight = #/==([^=\n]+)==/#
    nonisolated(unsafe) static let blockID = #/\s\^([A-Za-z0-9-]+)\s*$/#
    nonisolated(unsafe) static let tag = #/(?:^|\s)#([\p{L}\p{N}_\/-]*[\p{L}_\/-][\p{L}\p{N}_\/-]*)/#
    nonisolated(unsafe) static let heading = #/^(#{1,6})\s+(.*?)(?:\s+#+)?\s*$/#
    nonisolated(unsafe) static let tableSeparator = #/^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$/#
    nonisolated(unsafe) static let callout = #/^\s*>\s*\[!([A-Za-z0-9-]+)\][+-]?\s*(.*)$/#
    nonisolated(unsafe) static let listItem = #/^\s*(?:[-*+]|\d+[.)])\s+/#
    nonisolated(unsafe) static let task = #/^\s*(?:[-*+]|\d+[.)])\s+\[([ xX])\]/#
    nonisolated(unsafe) static let standaloneEmbed = #/^\s*!\[\[([^\]]+)\]\]\s*$/#
}

// MARK: Blocks

private struct Builder {
    var note: ParsedNote
    private var headingPath: [(level: Int, text: String)] = []

    init(note: ParsedNote) { self.note = note }

    private var lines: [String] { note.lines }

    mutating func run() {
        var index = note.frontmatter.bodyStart
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                index = code(at: index, fence: String(trimmed.prefix(3)))
            } else if let match = line.wholeMatch(of: Pattern.heading) {
                heading(level: match.1.count, text: String(match.2), line: index)
                index += 1
            } else if isTableStart(at: index) {
                index = table(at: index)
            } else if line.wholeMatch(of: Pattern.callout) != nil {
                index = callout(at: index)
            } else if line.firstMatch(of: Pattern.listItem) != nil {
                index = list(at: index)
            } else if line.wholeMatch(of: Pattern.standaloneEmbed) != nil {
                index = standaloneEmbed(at: index)
            } else {
                index = paragraph(at: index)
            }
        }
    }

    // MARK: Each kind

    private mutating func code(at start: Int, fence: String) -> Int {
        var end = start + 1
        while end < lines.count, !lines[end].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { end += 1 }
        let last = min(end + 1, lines.count)
        // Code is kept as written: nothing in it is a link, an embed or a tag.
        add(.code, lines[start..<last].joined(separator: "\n"), start: start + 1, end: last)
        return end + 1
    }

    private mutating func heading(level: Int, text: String, line: Int) {
        let cleaned = clean(text).trimmingCharacters(in: .whitespaces)
        headingPath.removeAll { $0.level >= level }
        headingPath.append((level, cleaned))
        add(.heading, cleaned, level: level, start: line + 1, end: line + 1)
    }

    private func isTableStart(at index: Int) -> Bool {
        lines[index].contains("|") && index + 1 < lines.count
            && lines[index + 1].wholeMatch(of: Pattern.tableSeparator) != nil
    }

    private mutating func table(at start: Int) -> Int {
        var end = start + 2
        while end < lines.count, lines[end].contains("|"),
            !lines[end].trimmingCharacters(in: .whitespaces).isEmpty
        {
            end += 1
        }
        let rows = lines[start..<end].map { clean($0) }
        add(.table, rows.joined(separator: "\n"), start: start + 1, end: end)
        return end
    }

    private mutating func callout(at start: Int) -> Int {
        guard let match = lines[start].wholeMatch(of: Pattern.callout) else { return start + 1 }
        var end = start + 1
        var body: [String] = []
        while end < lines.count, lines[end].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
            body.append(clean(stripQuote(lines[end])))
            end += 1
        }
        let type = String(match.1)
        let title = String(match.2).trimmingCharacters(in: .whitespaces)
        let head = (title.isEmpty ? type.capitalized : clean(title)) + " (" + type + ")"
        add(.callout, ([head] + body).joined(separator: "\n"), start: start + 1, end: end)
        return end
    }

    private mutating func list(at start: Int) -> Int {
        var end = start
        var items: [String] = []
        var tasks = 0
        var topLevel = 0
        while end < lines.count {
            let line = lines[end]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                // A blank line continues the list only when the next line is an item or is indented.
                var next = end + 1
                while next < lines.count, lines[next].trimmingCharacters(in: .whitespaces).isEmpty { next += 1 }
                if next < lines.count,
                    lines[next].firstMatch(of: Pattern.listItem) != nil || lines[next].hasPrefix("  ")
                        || lines[next].hasPrefix("\t")
                {
                    end = next
                    continue
                }
                break
            }
            if line.firstMatch(of: Pattern.listItem) != nil {
                if !(line.hasPrefix(" ") || line.hasPrefix("\t")) { topLevel += 1 }
                if line.firstMatch(of: Pattern.task) != nil { tasks += 1 }
                items.append(clean(line))
                end += 1
            } else if line.hasPrefix(" ") || line.hasPrefix("\t") {
                items.append(clean(line))
                end += 1
            } else if line.wholeMatch(of: Pattern.heading) != nil || line.contains("```")
                || line.trimmingCharacters(in: .whitespaces).hasPrefix(">")
            {
                break
            } else {
                // A line that continues the last item.
                items.append(clean(line))
                end += 1
            }
        }
        let isTaskList = tasks > 0 && tasks * 2 >= max(topLevel, 1)
        add(isTaskList ? .task : .list, items.joined(separator: "\n"), start: start + 1, end: end)
        return end
    }

    private mutating func standaloneEmbed(at start: Int) -> Int {
        let text = clean(lines[start])
        let target = lines[start].wholeMatch(of: Pattern.standaloneEmbed).map {
            String($0.1).components(separatedBy: "|")[0]
        }
        let isImage = target.map { VaultFiles.isImage($0.components(separatedBy: "#")[0]) } ?? false
        add(isImage ? .image : .paragraph, text, start: start + 1, end: start + 1)
        return start + 1
    }

    private mutating func paragraph(at start: Int) -> Int {
        var end = start
        var parts: [String] = []
        while end < lines.count {
            let line = lines[end]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || line.wholeMatch(of: Pattern.heading) != nil || trimmed.hasPrefix("```")
                || trimmed.hasPrefix("~~~") || line.firstMatch(of: Pattern.listItem) != nil
            {
                break
            }
            if end > start, line.wholeMatch(of: Pattern.callout) != nil { break }
            if end > start, isTableStart(at: end) { break }
            parts.append(clean(trimmed.hasPrefix(">") ? stripQuote(line) : line))
            end += 1
        }
        if end == start { end = start + 1 }
        add(.paragraph, parts.joined(separator: "\n"), start: start + 1, end: end)
        return end
    }

    // MARK: Helpers

    private mutating func add(_ kind: BlockKind, _ text: String, level: Int = 0, start: Int, end: Int) {
        // A `^id` at the end of the block's last line names it.
        if let last = lines[min(end, lines.count) - 1] as String?,
            let match = last.firstMatch(of: Pattern.blockID)
        {
            note.blockIDs[String(match.1)] = note.blocks.count
        }
        note.blocks.append(
            Block(kind: kind, text: text, level: level, location: Location(lineStart: start, lineEnd: end)))
    }

    private func stripQuote(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        while text.hasPrefix(">") {
            text.removeFirst()
            if text.hasPrefix(" ") { text.removeFirst() }
        }
        return text
    }

    /// `text` as the model and the index read it, and the links and tags in it noted.
    private mutating func clean(_ text: String) -> String {
        var result = text
        let blockIndex = note.blocks.count
        let path = headingPath.map(\.text)
        var references: [NoteReference] = []
        result = result.replacing(Pattern.embed) { match in
            let inner = String(match.1)
            let target = inner.components(separatedBy: "|")[0]
            references.append(
                NoteReference(
                    kind: .embed, target: target, label: Self.name(of: target), blockIndex: blockIndex,
                    headingPath: path))
            let label = Self.name(of: target)
            let base = target.components(separatedBy: "#")[0]
            if VaultFiles.isImage(base) { return "[image: \(label)]" }
            if VaultFiles.isPDF(base) { return "[pdf: \(label)]" }
            return base.isEmpty || VaultFiles.isNote(base) || (base as NSString).pathExtension.isEmpty
                ? "[embedded note: \(label)]" : "[file: \(label)]"
        }
        result = result.replacing(Pattern.wikilink) { match in
            let parts = String(match.1).components(separatedBy: "|")
            let target = parts[0]
            let shown =
                parts.count > 1
                ? parts[1]
                : target.components(separatedBy: "#").filter { !$0.isEmpty }.joined(separator: " > ")
            references.append(
                NoteReference(kind: .link, target: target, label: shown, blockIndex: blockIndex, headingPath: path))
            return shown
        }
        result = result.replacing(Pattern.markdownImage) { match in
            references.append(
                NoteReference(
                    kind: .image, target: String(match.2), label: String(match.1), blockIndex: blockIndex,
                    headingPath: path))
            return "[image: \(match.1)]"
        }
        result = result.replacing(Pattern.highlight) { String($0.1) }
        result = result.replacing(Pattern.blockID) { _ in "" }
        for match in result.matches(of: Pattern.tag) { note.tags.append(String(match.1)) }
        note.references += references
        return result
    }

    /// The file name of a target, without its folders, heading or extension: `Trips/Lisbon#Plan` is `Lisbon`.
    static func name(of target: String) -> String {
        let base = target.components(separatedBy: "#")[0]
        return ((base as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
