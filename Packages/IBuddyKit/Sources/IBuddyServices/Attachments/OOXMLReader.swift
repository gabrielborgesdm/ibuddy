internal import Foundation
internal import IBuddyCore
internal import UniformTypeIdentifiers

/// The Office formats IBuddy reads.
enum OOXMLFormat {
    case word, spreadsheet, presentation

    init?(_ type: UTType) {
        switch type.identifier {
        case "org.openxmlformats.wordprocessingml.document": self = .word
        case "org.openxmlformats.spreadsheetml.sheet": self = .spreadsheet
        case "org.openxmlformats.presentationml.presentation": self = .presentation
        default: return nil
        }
    }
}

/// Reads the text of DOCX, XLSX and PPTX files.
///
/// These are ZIP archives of XML. A word processing file gives its paragraphs in order, a spreadsheet each
/// sheet's name followed by its rows with tab-separated cells, and a presentation its slides in order.
struct OOXMLReader {
    /// Characters kept at most.
    static let maxCharacters = 2_000_000
    /// The last column a spreadsheet can have ("XFD"), counted from 0.
    ///
    /// Cells past it are ignored.
    static let lastColumn = 16_383
    /// Sheets read at most.
    static let maxSheets = 1_000

    func read(_ data: Data, as format: OOXMLFormat, progress: (@Sendable (Double) -> Void)?) throws -> ExtractedDocument
    {
        let archive = try ZipArchive(data)
        let text = TextBudget(limit: Self.maxCharacters)
        var unitCount: Int?
        var unit: ExtractionSummary.Unit?
        do {
            switch format {
            case .word:
                try readWord(archive, into: text)
            case .spreadsheet:
                unit = .sheets
                try readSpreadsheet(archive, into: text, count: &unitCount, progress: progress)
            case .presentation:
                unit = .slides
                try readPresentation(archive, into: text, count: &unitCount, progress: progress)
            }
        } catch is TextBudget.Exhausted {
            // The text so far is kept, and the summary says it stopped.
        }
        return Self.finish(text, unitCount: unitCount, unit: unit)
    }

    // MARK: Word

    private func readWord(_ archive: ZipArchive, into text: TextBudget) throws {
        guard let xml = try archive.contents(of: "word/document.xml") else { throw DocumentExtractionError.unreadable }
        try XMLWalker.walk(xml) { event in
            switch event {
            case .start("w:tab", _): try text.append("\t")
            case .start("w:br", _), .start("w:cr", _): try text.append("\n")
            case .end("w:tc"): try text.append("\t")
            case .end("w:p"): try text.append("\n")
            case .text(let run, let element) where element == "w:t": try text.append(run)
            default: break
            }
        }
    }

    // MARK: Spreadsheet

    private func readSpreadsheet(
        _ archive: ZipArchive, into text: TextBudget, count: inout Int?, progress: (@Sendable (Double) -> Void)?
    ) throws {
        let shared = try sharedStrings(in: archive)
        let sheets = try sheetParts(in: archive)
        guard !sheets.isEmpty else { throw DocumentExtractionError.unreadable }
        count = sheets.count
        for (index, sheet) in sheets.enumerated() {
            try Task.checkCancellation()
            guard let xml = try archive.contents(of: sheet.path) else { continue }
            try text.append("## Sheet: \(sheet.name)\n")
            try rows(of: xml, shared: shared, into: text)
            progress?(Double(index + 1) / Double(sheets.count))
        }
    }

    private func sharedStrings(in archive: ZipArchive) throws -> [String] {
        guard let xml = try archive.contents(of: "xl/sharedStrings.xml") else { return [] }
        var strings: [String] = []
        var current = ""
        var inItem = false
        try XMLWalker.walk(xml) { event in
            switch event {
            case .start("si", _):
                inItem = true
                current = ""
            case .end("si"):
                inItem = false
                strings.append(current)
            case .text(let run, let element) where inItem && element == "t": current += run
            default: break
            }
        }
        return strings
    }

    /// The sheets in workbook order, with the part each one is stored in.
    ///
    /// Each part is listed once, and at most ``maxSheets`` of them, so a workbook that names one part many times
    /// can't make it be read again and again.
    private func sheetParts(in archive: ZipArchive) throws -> [(name: String, path: String)] {
        var seen: Set<String> = []
        return try allSheetParts(in: archive)
            .filter { seen.insert($0.path).inserted }
            .prefix(Self.maxSheets)
            .map { $0 }
    }

    private func allSheetParts(in archive: ZipArchive) throws -> [(name: String, path: String)] {
        var named: [(name: String, relationship: String)] = []
        if let workbook = try archive.contents(of: "xl/workbook.xml") {
            try XMLWalker.walk(workbook) { event in
                if case .start("sheet", let attributes) = event, let name = attributes["name"] {
                    named.append((name, attributes["r:id"] ?? ""))
                }
            }
        }
        var targets: [String: String] = [:]
        if let relationships = try archive.contents(of: "xl/_rels/workbook.xml.rels") {
            try XMLWalker.walk(relationships) { event in
                if case .start("Relationship", let attributes) = event, let id = attributes["Id"],
                    let target = attributes["Target"]
                {
                    targets[id] = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
                }
            }
        }
        let byNumber = archive.names
            .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { Self.number(in: $0) < Self.number(in: $1) }
        if !named.isEmpty {
            var result: [(name: String, path: String)] = []
            for (index, sheet) in named.enumerated() {
                let path = targets[sheet.relationship] ?? (index < byNumber.count ? byNumber[index] : nil)
                if let path { result.append((sheet.name, path)) }
            }
            return result
        }
        return byNumber.enumerated().map { ("Sheet \($0.offset + 1)", $0.element) }
    }

    /// Adds the rows of a sheet to `text`, as tab-separated lines.
    ///
    /// Each cell is counted against the budget as it is read, so a row of many cells that repeat a long shared
    /// string stops at the limit instead of being built first.
    private func rows(of xml: Data, shared: [String], into text: TextBudget) throws {
        var cells: [Int: String] = [:]
        var column = 0
        var type = ""
        var value = ""
        // The open `v` (a value) and `is` (an inline string) elements, whose text is the cell's.
        var open: Set<String> = []
        try XMLWalker.walk(xml) { event in
            switch event {
            case .start("row", _):
                cells = [:]
                text.startRow()
            case .start("c", let attributes):
                type = attributes["t"] ?? ""
                column = attributes["r"].map(Self.columnIndex) ?? (cells.keys.max().map { $0 + 1 } ?? 0)
                value = ""
            case .start(let name, _) where name == "v" || name == "is": open.insert(name)
            case .end(let name) where name == "v" || name == "is": open.remove(name)
            case .text(let run, let element)
            where (open.contains("v") && element == "v") || (open.contains("is") && element == "t"):
                value += run
            case .end("c"):
                guard column <= Self.lastColumn, let cell = Self.cellText(type: type, value: value, shared: shared)
                else { break }
                try text.reserveInRow(cell.count + 1)
                cells[column] = cell
            case .end("row"): try text.append(Self.line(of: cells))
            default: break
            }
        }
    }

    /// A cell's text, a shared string, a Boolean or the value as written, with tabs made spaces, or `nil` when
    /// it is empty.
    private static func cellText(type: String, value: String, shared: [String]) -> String? {
        let text: String
        switch type {
        case "s": text = Int(value).flatMap { $0 >= 0 && $0 < shared.count ? shared[$0] : nil } ?? ""
        case "b": text = value == "1" ? "TRUE" : "FALSE"
        default: text = value
        }
        return text.isEmpty ? nil : text.replacingOccurrences(of: "\t", with: " ")
    }

    /// A row as tab-separated text, with empty cells kept in place, or nothing for an empty row.
    private static func line(of cells: [Int: String]) -> String {
        guard let last = cells.keys.max() else { return "" }
        return (0...last).map { cells[$0] ?? "" }.joined(separator: "\t") + "\n"
    }

    /// The column of a cell reference such as "C7", counted from 0.
    ///
    /// A reference past the last column a spreadsheet can have gives a column past ``lastColumn``, so the cell is
    /// ignored. The letters stop counting there, so a long run of them can't overflow.
    static func columnIndex(_ reference: String) -> Int {
        var index = 0
        for scalar in reference.unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { break }
            index = index * 26 + Int(scalar.value - 64)
            if index > lastColumn + 1 { return lastColumn + 1 }
        }
        return max(index - 1, 0)
    }

    // MARK: Presentation

    private func readPresentation(
        _ archive: ZipArchive, into text: TextBudget, count: inout Int?, progress: (@Sendable (Double) -> Void)?
    ) throws {
        let slides = archive.names
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { Self.number(in: $0) < Self.number(in: $1) }
        guard !slides.isEmpty else { throw DocumentExtractionError.unreadable }
        count = slides.count
        for (index, path) in slides.enumerated() {
            try Task.checkCancellation()
            guard let xml = try archive.contents(of: path) else { continue }
            try text.append("## Slide \(index + 1)\n")
            try XMLWalker.walk(xml) { event in
                switch event {
                case .end("a:p"): try text.append("\n")
                case .text(let run, let element) where element == "a:t": try text.append(run)
                default: break
                }
            }
            progress?(Double(index + 1) / Double(slides.count))
        }
    }

    // MARK: Shared

    private static func number(in path: String) -> Int {
        Int(path.filter(\.isNumber)) ?? 0
    }

    private static func finish(
        _ text: TextBudget, unitCount: Int?, unit: ExtractionSummary.Unit?
    ) -> ExtractedDocument {
        let result = text.text
        let stopped = text.isExhausted
        // Headings and markers aren't content: a file with only those has no text.
        let content = result.split(separator: "\n").filter { !$0.hasPrefix("## ") }.joined()
        let characters = content.allSatisfy(\.isWhitespace) ? 0 : result.count
        return ExtractedDocument(
            text: characters == 0 ? "" : result,
            summary: ExtractionSummary(
                unitCount: unitCount, unit: unit, characters: characters, stoppedAtLimit: stopped))
    }
}

/// Walks the elements of an XML part, telling the caller about starts, ends and the text of each element.
enum XMLWalker {
    enum Event {
        case start(String, [String: String])
        case end(String)
        /// Text, with the name of the element it sits in.
        case text(String, element: String)
    }

    /// Parses `data`, calling `handle` for each event.
    ///
    /// When `handle` throws, parsing stops and the error is thrown from here.
    static func walk(_ data: Data, _ handle: @escaping (Event) throws -> Void) throws {
        let delegate = Delegate(handle)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        delegate.parser = parser
        let parsed = parser.parse()
        if let error = delegate.error { throw error }
        guard parsed else { throw DocumentExtractionError.unreadable }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        private let handle: (Event) throws -> Void
        private var stack: [String] = []
        weak var parser: XMLParser?
        /// What `handle` threw, which stopped the parse.
        private(set) var error: (any Error)?

        init(_ handle: @escaping (Event) throws -> Void) { self.handle = handle }

        private func send(_ event: Event) {
            guard error == nil else { return }
            do { try handle(event) } catch {
                self.error = error
                parser?.abortParsing()
            }
        }

        func parser(
            _: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?,
            attributes: [String: String]
        ) {
            stack.append(name)
            send(.start(name, attributes))
        }

        func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
            send(.end(name))
            _ = stack.popLast()
        }

        func parser(_: XMLParser, foundCharacters string: String) {
            if let element = stack.last { send(.text(string, element: element)) }
        }
    }
}

/// Text being read out of a document, which stops at a number of characters.
///
/// Every addition is counted as it is made, so no input, however it repeats itself, builds more text than the limit
/// before reading stops.
final class TextBudget {
    /// Thrown when the limit is reached.
    ///
    /// The text read so far is kept.
    struct Exhausted: Error {}

    private let limit: Int
    private(set) var text = ""
    private var count = 0
    /// Characters held for the row being read, which is added in one piece when it ends.
    private var rowReserved = 0
    /// Whether reading stopped at the limit.
    private(set) var isExhausted = false

    init(limit: Int) {
        self.limit = limit
    }

    /// Adds `piece`, or as much of it as fits, and throws ``Exhausted`` when it doesn't all fit.
    func append(_ piece: String) throws {
        let length = piece.count
        rowReserved = 0
        if count + length <= limit {
            text += piece
            count += length
            return
        }
        text += piece.prefix(limit - count)
        count = limit
        isExhausted = true
        throw Exhausted()
    }

    /// Starts counting a new row.
    func startRow() {
        rowReserved = 0
    }

    /// Counts `characters` more for the row being read, and throws ``Exhausted`` once the row can't fit.
    func reserveInRow(_ characters: Int) throws {
        rowReserved += characters
        guard count + rowReserved > limit else { return }
        isExhausted = true
        throw Exhausted()
    }
}
