internal import Foundation
public import IBuddyPluginSDK

/// A passage the engine indexes: a run of consecutive blocks of one document.
public struct Chunk: Sendable, Hashable {
    /// The document it comes from.
    public var documentID: String
    /// Its position among the document's chunks.
    public var ordinal: Int
    /// The headings above it, outermost first.
    public var headingPath: [String]
    /// The text of its blocks, separated by blank lines.
    public var text: String
    /// The kind of its largest block.
    public var blockKind: BlockKind
    /// Every kind of block it holds.
    public var blockKinds: [BlockKind]
    /// Where it sits in the document.
    public var location: Location
    /// `title › heading › heading · key: value`, built from the document with no model call.
    public var header: String
}

/// Sizes passages from typed blocks.
///
/// A table, list, task list, code block or callout is never split across passages. A single one larger than
/// ``Limits/atomicCutoff`` becomes its own passages, cut only at line boundaries, and a table repeats its header
/// row in each.
public enum Chunker {
    /// How big passages get.
    public enum Limits {
        /// About how long a passage grows before the next block starts another.
        public static let target = 1_200
        /// A paragraph longer than this is split at sentence ends.
        public static let maxParagraph = 2_400
        /// A table, list, task list, code block or callout longer than this is cut at line boundaries.
        public static let atomicCutoff = 4_000
        /// A heading starts a new passage only when the current one is at least this long.
        public static let minimumBeforeHeading = 300
    }

    /// The header of every passage of `document`.
    static func header(for document: SourceDocument, headingPath: [String]) -> String {
        var header = ([document.title] + headingPath).joined(separator: " \u{203A} ")
        let properties = document.headerKeys.compactMap { key -> String? in
            guard let value = document.metadata[key], !value.isEmpty else { return nil }
            return "\(key): \(value)"
        }
        if !properties.isEmpty { header += " \u{00B7} " + properties.joined(separator: "; ") }
        return header
    }

    /// The passages of `document`.
    public static func chunks(for document: SourceDocument) -> [Chunk] {
        var assembler = Assembler(document: document)
        for block in document.blocks { assembler.take(block) }
        assembler.flush()
        return assembler.out
    }

    /// Collects blocks into passages, in the order the document has them.
    private struct Assembler {
        let document: SourceDocument
        var out: [Chunk] = []
        var headings: [(level: Int, text: String)] = []
        var current: [Block] = []
        var length = 0
        var path: [String] = []

        init(document: SourceDocument) { self.document = document }

        /// Ends the passage being collected.
        mutating func flush() {
            defer {
                current = []
                length = 0
            }
            let text = current.map(\.text).joined(separator: "\n\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let lines = current.compactMap(\.location.lineStart)
            let ends = current.compactMap(\.location.lineEnd)
            let pages = current.compactMap(\.location.page)
            let biggest = current.filter { $0.kind != .heading }.max { $0.text.count < $1.text.count }
            out.append(
                Chunk(
                    documentID: document.id, ordinal: out.count, headingPath: path, text: text,
                    blockKind: biggest?.kind ?? current.first?.kind ?? .paragraph,
                    blockKinds: Array(Set(current.map(\.kind))).sorted { $0.rawValue < $1.rawValue },
                    location: Location(lineStart: lines.min(), lineEnd: ends.max(), page: pages.min()),
                    header: Chunker.header(for: document, headingPath: path)))
        }

        /// Adds a block to the passage, ending it first when the block doesn't belong in it.
        mutating func add(_ block: Block) {
            if current.isEmpty { path = headings.map(\.text) }
            // A passage never crosses a page.
            if let page = block.location.page, let last = current.last?.location.page, page != last {
                flush()
                path = headings.map(\.text)
            }
            if length > 0, length + block.text.count > Limits.target {
                flush()
                path = headings.map(\.text)
            }
            current.append(block)
            length += block.text.count
        }

        /// Takes the next block of the document.
        mutating func take(_ block: Block) {
            switch block.kind {
            case .heading:
                addHeading(block)
            case .paragraph, .page, .image:
                if block.text.count > Limits.maxParagraph {
                    for piece in Chunker.splitText(block.text, limit: Limits.target) {
                        add(Block(kind: block.kind, text: piece, location: block.location))
                    }
                } else {
                    add(block)
                }
            case .table, .list, .task, .code, .callout:
                if block.text.count > Limits.atomicCutoff {
                    for piece in Chunker.cutAtLines(block) { add(piece) }
                } else {
                    add(block)
                }
            }
        }

        private mutating func addHeading(_ block: Block) {
            if length >= Limits.minimumBeforeHeading { flush() }
            while let last = headings.last, last.level >= block.level { headings.removeLast() }
            headings.append((block.level, block.text))
            // A passage that has only headings so far takes the deepest path.
            if current.allSatisfy({ $0.kind == .heading }) { path = headings.map(\.text) }
            // The heading line stays in the body too, so a word search on it finds the section.
            let marks = String(repeating: "#", count: max(block.level, 1))
            current.append(
                Block(kind: .heading, text: "\(marks) \(block.text)", level: block.level, location: block.location))
            length += block.text.count + block.level + 1
        }
    }

    /// A big atomic block as pieces, cut between lines.
    ///
    /// A piece has at most ``Limits/atomicCutoff`` characters. A table repeats its header row and separator in each
    /// piece.
    static func cutAtLines(_ block: Block) -> [Block] {
        let lines = block.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let repeated = block.kind == .table ? Array(lines.prefix(2)) : []
        var pieces: [[String]] = []
        var piece: [String] = []
        var size = 0
        for line in lines {
            if size + line.count + 1 > Limits.atomicCutoff, piece.count > repeated.count {
                pieces.append(piece)
                piece = repeated
                size = repeated.reduce(0) { $0 + $1.count + 1 }
            }
            piece.append(line)
            size += line.count + 1
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces.map { Block(kind: block.kind, text: $0.joined(separator: "\n"), location: block.location) }
    }

    /// Splits text at line breaks and sentence ends (Latin, CJK, Arabic and Devanagari), never inside a word, and
    /// cuts a single run longer than `limit` hard.
    static func splitText(_ text: String, limit: Int) -> [String] {
        let terminals: Set<Character> = [".", "!", "?", "\u{3002}", "\u{FF01}", "\u{FF1F}", "\u{061F}", "\u{0964}"]
        let wide: Set<Character> = ["\u{3002}", "\u{FF01}", "\u{FF1F}"]
        var units: [String] = []
        var buffer = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            buffer.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let endsSentence =
                terminals.contains(character) && (next == nil || next?.isWhitespace == true || wide.contains(character))
            if character == "\n" || endsSentence {
                units.append(buffer)
                buffer = ""
            }
        }
        if !buffer.isEmpty { units.append(buffer) }
        var out: [String] = []
        var current = ""
        for unit in units {
            if unit.count > limit {
                if !current.isEmpty {
                    out.append(current)
                    current = ""
                }
                var rest = Substring(unit)
                while rest.count > limit {
                    out.append(String(rest.prefix(limit)))
                    rest = rest.dropFirst(limit)
                }
                current = String(rest)
                continue
            }
            if current.count + unit.count > limit, !current.isEmpty {
                out.append(current)
                current = ""
            }
            current += unit
        }
        if !current.isEmpty { out.append(current) }
        return out.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
