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

    func read(_ data: Data, as format: OOXMLFormat, progress: (@Sendable (Double) -> Void)?) throws -> ExtractedDocument
    {
        let archive = try ZipArchive(data)
        switch format {
        case .word: return try readWord(archive)
        case .spreadsheet: return try readSpreadsheet(archive, progress: progress)
        case .presentation: return try readPresentation(archive, progress: progress)
        }
    }

    // MARK: Word

    private func readWord(_ archive: ZipArchive) throws -> ExtractedDocument {
        guard let xml = try archive.contents(of: "word/document.xml") else { throw DocumentExtractionError.unreadable }
        var text = ""
        var inTable = 0
        try XMLWalker.walk(xml) { event in
            switch event {
            case .start("w:tab", _): text += "\t"
            case .start("w:br", _), .start("w:cr", _): text += "\n"
            case .start("w:tbl", _): inTable += 1
            case .end("w:tbl"): inTable -= 1
            case .end("w:tc"): text += "\t"
            case .end("w:p"): text += "\n"
            case .text(let run, let element) where element == "w:t": text += run
            default: break
            }
        }
        return Self.finish(text, unitCount: nil, unit: nil)
    }

    // MARK: Spreadsheet

    private func readSpreadsheet(
        _ archive: ZipArchive, progress: (@Sendable (Double) -> Void)?
    ) throws -> ExtractedDocument {
        let shared = try sharedStrings(in: archive)
        let sheets = try sheetParts(in: archive)
        guard !sheets.isEmpty else { throw DocumentExtractionError.unreadable }
        var text = ""
        for (index, sheet) in sheets.enumerated() {
            try Task.checkCancellation()
            guard let xml = try archive.contents(of: sheet.path) else { continue }
            text += "## Sheet: \(sheet.name)\n"
            text += try rows(of: xml, shared: shared)
            progress?(Double(index + 1) / Double(sheets.count))
            if text.count > Self.maxCharacters { break }
        }
        return Self.finish(text, unitCount: sheets.count, unit: .sheets)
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
    private func sheetParts(in archive: ZipArchive) throws -> [(name: String, path: String)] {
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

    private func rows(of xml: Data, shared: [String]) throws -> String {
        var output = ""
        var cells: [Int: String] = [:]
        var column = 0
        var type = ""
        var value = ""
        // The open `v` (a value) and `is` (an inline string) elements, whose text is the cell's.
        var open: Set<String> = []
        try XMLWalker.walk(xml) { event in
            switch event {
            case .start("row", _): cells = [:]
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
                if let text = Self.cellText(type: type, value: value, shared: shared) { cells[column] = text }
            case .end("row"): output += Self.line(of: cells)
            default: break
            }
        }
        return output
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

    private static func columnIndex(_ reference: String) -> Int {
        var index = 0
        for scalar in reference.unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { break }
            index = index * 26 + Int(scalar.value - 64)
        }
        return max(index - 1, 0)
    }

    // MARK: Presentation

    private func readPresentation(
        _ archive: ZipArchive, progress: (@Sendable (Double) -> Void)?
    ) throws -> ExtractedDocument {
        let slides = archive.names
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { Self.number(in: $0) < Self.number(in: $1) }
        guard !slides.isEmpty else { throw DocumentExtractionError.unreadable }
        var text = ""
        for (index, path) in slides.enumerated() {
            try Task.checkCancellation()
            guard let xml = try archive.contents(of: path) else { continue }
            text += "## Slide \(index + 1)\n"
            try XMLWalker.walk(xml) { event in
                switch event {
                case .end("a:p"): text += "\n"
                case .text(let run, let element) where element == "a:t": text += run
                default: break
                }
            }
            progress?(Double(index + 1) / Double(slides.count))
            if text.count > Self.maxCharacters { break }
        }
        return Self.finish(text, unitCount: slides.count, unit: .slides)
    }

    // MARK: Shared

    private static func number(in path: String) -> Int {
        Int(path.filter(\.isNumber)) ?? 0
    }

    private static func finish(_ text: String, unitCount: Int?, unit: ExtractionSummary.Unit?) -> ExtractedDocument {
        var result = text
        var stopped = false
        if result.count > maxCharacters {
            result = String(result.prefix(maxCharacters))
            stopped = true
        }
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

    static func walk(_ data: Data, _ handle: @escaping (Event) -> Void) throws {
        let delegate = Delegate(handle)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw DocumentExtractionError.unreadable }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        private let handle: (Event) -> Void
        private var stack: [String] = []

        init(_ handle: @escaping (Event) -> Void) { self.handle = handle }

        func parser(
            _: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?,
            attributes: [String: String]
        ) {
            stack.append(name)
            handle(.start(name, attributes))
        }

        func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
            handle(.end(name))
            _ = stack.popLast()
        }

        func parser(_: XMLParser, foundCharacters string: String) {
            if let element = stack.last { handle(.text(string, element: element)) }
        }
    }
}
