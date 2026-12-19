import CoreGraphics
import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing
import UniformTypeIdentifiers

@testable import IBuddyServices

/// Files built to make the readers run out of memory or crash: each is cut short or refused instead.
@Suite("Hostile documents")
struct HostileDocumentTests {
    private let extractor = DocumentTextExtractor()
    private let sheetType = UTType("org.openxmlformats.spreadsheetml.sheet") ?? .data

    /// A workbook whose sheets all come from the XML given, with the shared strings given.
    private func workbook(sheets: [(name: String, part: String)], parts: [String: String], shared: [String]) -> Data {
        var entries = parts.map { Fixtures.ZipEntry(name: "xl/worksheets/\($0.key)", data: Data($0.value.utf8)) }
        var listed = ""
        var relationships = ""
        for (index, sheet) in sheets.enumerated() {
            listed += "<sheet name=\"\(sheet.name)\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
            relationships += "<Relationship Id=\"rId\(index + 1)\" Target=\"worksheets/\(sheet.part)\"/>"
        }
        let strings = shared.map { "<si><t>\($0)</t></si>" }.joined()
        entries.append(Fixtures.ZipEntry(name: "xl/sharedStrings.xml", data: Data("<sst>\(strings)</sst>".utf8)))
        entries.append(
            Fixtures.ZipEntry(
                name: "xl/workbook.xml", data: Data("<workbook><sheets>\(listed)</sheets></workbook>".utf8)))
        entries.append(
            Fixtures.ZipEntry(
                name: "xl/_rels/workbook.xml.rels",
                data: Data("<Relationships>\(relationships)</Relationships>".utf8)))
        return Fixtures.zip(entries)
    }

    @Test(.spec("chat-attachments/a-file-built-to-expand-is-cut-short"))
    func cellsFarOutsideASheetAreSkipped() async throws {
        let sheet = """
            <worksheet><sheetData><row r="1">\
            <c r="A1" t="s"><v>0</v></c>\
            <c r="ZZZZZZZZZZZZZZZZZZZZZZZZZZZZ1" t="s"><v>0</v></c>\
            <c r="XFE1" t="s"><v>0</v></c>\
            <c r="B1"><v>42</v></c>\
            </row></sheetData></worksheet>
            """
        let file = workbook(sheets: [("Budget", "sheet1.xml")], parts: ["sheet1.xml": sheet], shared: ["Rent"])

        let result = try await extractor.extract(file, type: sheetType)

        #expect(result.text == "## Sheet: Budget\nRent\t42\n", "Cells past the last real column are left out")
    }

    @Test(.spec("chat-attachments/a-file-built-to-expand-is-cut-short"))
    func oneSheetListedManyTimesIsReadOnce() async throws {
        let sheet = "<worksheet><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
        let listed = (1...3_000).map { (name: "Sheet \($0)", part: "sheet1.xml") }
        let file = workbook(sheets: listed, parts: ["sheet1.xml": sheet], shared: [])

        let result = try await extractor.extract(file, type: sheetType)

        #expect(result.summary.unitCount == 1, "The part is read once, whatever the workbook lists")
    }

    @Test("reading the same entry over and over stops at the archive's inflate limit")
    func repeatedReadsStopAtTheLimit() throws {
        let megabyte = Data(repeating: 65, count: 1_024 * 1_024)
        let archive = try ZipArchive(Fixtures.zip([Fixtures.ZipEntry(name: "part.xml", data: megabyte)]))
        let reads = ZipArchive.maxTotalUncompressed / megabyte.count

        for _ in 0..<reads { _ = try archive.contents(of: "part.xml") }

        #expect(throws: DocumentExtractionError.tooLarge) { try archive.contents(of: "part.xml") }
    }

    @Test("a huge scanned page is drawn no larger than 4,096 pixels on its longest side")
    func scannedPagesAreDrawnAtABoundedSize() {
        let poster = CGSize(width: 14_400, height: 14_400)
        #expect(poster.width * PDFTextReader.renderScale(for: poster) <= 4_096)
        let letter = CGSize(width: 612, height: 792)
        #expect(
            PDFTextReader.renderScale(for: letter) == PDFTextReader.recognitionScale, "A normal page keeps its scale")
    }
}
