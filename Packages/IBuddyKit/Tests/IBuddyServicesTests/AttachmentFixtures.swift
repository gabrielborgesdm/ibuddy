import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import IBuddyServices

/// Builds ZIP archives (and so DOCX, XLSX and PPTX files) and PDFs for tests, with no fixture files.
enum Fixtures {
    // MARK: ZIP

    struct ZipEntry {
        var name: String
        var data: Data
        var deflate = true
        /// Overrides the inflated size written in the headers, to make a file that claims to be huge.
        var declaredSize: Int?
        var encrypted = false
    }

    static func zip(_ entries: [ZipEntry]) -> Data {
        var body = Data()
        var directory = Data()
        for entry in entries {
            let compressed = entry.deflate ? deflate(entry.data) : entry.data
            let method: UInt16 = entry.deflate ? 8 : 0
            let flags: UInt16 = entry.encrypted ? 1 : 0
            let size = UInt32(entry.declaredSize ?? entry.data.count)
            let name = Data(entry.name.utf8)
            let offset = UInt32(body.count)
            let crc = crc32(entry.data)

            body.append(le32(0x0403_4B50))
            body += le16(20) + le16(flags) + le16(method) + le16(0) + le16(0)
            body += le32(crc) + le32(UInt32(compressed.count)) + le32(size)
            body += le16(UInt16(name.count)) + le16(0)
            body += name + compressed

            directory.append(le32(0x0201_4B50))
            directory += le16(20) + le16(20) + le16(flags) + le16(method) + le16(0) + le16(0)
            directory += le32(crc) + le32(UInt32(compressed.count)) + le32(size)
            directory += le16(UInt16(name.count)) + le16(0) + le16(0) + le16(0) + le16(0)
            directory += le32(0) + le32(offset) + name
        }
        var archive = body
        let directoryOffset = UInt32(archive.count)
        archive += directory
        archive.append(le32(0x0605_4B50))
        archive += le16(0) + le16(0) + le16(UInt16(entries.count)) + le16(UInt16(entries.count))
        archive += le32(UInt32(directory.count)) + le32(directoryOffset) + le16(0)
        return archive
    }

    private static func le16(_ value: UInt16) -> Data { Data([UInt8(value & 0xFF), UInt8(value >> 8)]) }
    private static func le32(_ value: UInt32) -> Data {
        Data((0..<4).map { UInt8((value >> (8 * UInt32($0))) & 0xFF) })
    }

    private static func deflate(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        return DeflateHelper.deflate(data)
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }

    // MARK: Office

    static func docx(paragraphs: [String], extra: [ZipEntry] = []) -> Data {
        let body = paragraphs.map { "<w:p><w:r><w:t xml:space=\"preserve\">\($0)</w:t></w:r></w:p>" }.joined()
        let xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>\
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>\(body)</w:body></w:document>
            """
        return zip([ZipEntry(name: "word/document.xml", data: Data(xml.utf8))] + extra)
    }

    /// Each sheet is a name and rows of cells.
    ///
    /// A cell that is `nil` is empty; text goes through the shared strings.
    static func xlsx(sheets: [(name: String, rows: [[String?]])]) -> Data {
        var strings: [String] = []
        func index(of text: String) -> Int {
            if let found = strings.firstIndex(of: text) { return found }
            strings.append(text)
            return strings.count - 1
        }
        var entries: [ZipEntry] = []
        var workbookSheets = ""
        var relationships = ""
        for (number, sheet) in sheets.enumerated() {
            var rowsXML = ""
            for (rowNumber, row) in sheet.rows.enumerated() {
                var cells = ""
                for (column, cell) in row.enumerated() {
                    guard let cell else { continue }
                    let reference = "\(Character(UnicodeScalar(UInt8(65 + column))))\(rowNumber + 1)"
                    if Double(cell) != nil {
                        cells += "<c r=\"\(reference)\"><v>\(cell)</v></c>"
                    } else {
                        cells += "<c r=\"\(reference)\" t=\"s\"><v>\(index(of: cell))</v></c>"
                    }
                }
                rowsXML += "<row r=\"\(rowNumber + 1)\">\(cells)</row>"
            }
            entries.append(
                ZipEntry(
                    name: "xl/worksheets/sheet\(number + 1).xml",
                    data: Data("<worksheet><sheetData>\(rowsXML)</sheetData></worksheet>".utf8)))
            workbookSheets += "<sheet name=\"\(sheet.name)\" sheetId=\"\(number + 1)\" r:id=\"rId\(number + 1)\"/>"
            relationships +=
                "<Relationship Id=\"rId\(number + 1)\" Target=\"worksheets/sheet\(number + 1).xml\"/>"
        }
        let shared = strings.map { "<si><t>\($0)</t></si>" }.joined()
        entries.append(ZipEntry(name: "xl/sharedStrings.xml", data: Data("<sst>\(shared)</sst>".utf8)))
        entries.append(
            ZipEntry(
                name: "xl/workbook.xml",
                data: Data("<workbook><sheets>\(workbookSheets)</sheets></workbook>".utf8)))
        entries.append(
            ZipEntry(
                name: "xl/_rels/workbook.xml.rels",
                data: Data("<Relationships>\(relationships)</Relationships>".utf8)))
        return zip(entries)
    }

    /// Slides are written in the order given, but named so that file order and slide order differ.
    static func pptx(slides: [String]) -> Data {
        // Written last-to-first so a reader that trusts archive order gets the slides backwards.
        let entries = slides.enumerated().reversed().map { index, text in
            ZipEntry(
                name: "ppt/slides/slide\(index + 1).xml",
                data: Data(
                    "<p:sld><p:txBody><a:p><a:r><a:t>\(text)</a:t></a:r></a:p></p:txBody></p:sld>".utf8))
        }
        return zip(entries)
    }

    // MARK: PDF

    static func textPDF(pages: [String]) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data),
            let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { return Data() }
        for text in pages {
            context.beginPDFPage(nil)
            draw(text, in: context, at: CGPoint(x: 72, y: 700), size: 24)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// A PDF whose page is a picture of `text`: no text layer.
    static func scannedPDF(text: String) -> Data {
        guard
            let bitmap = CGContext(
                data: nil, width: 1224, height: 1584, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return Data() }
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 1224, height: 1584))
        draw(text, in: bitmap, at: CGPoint(x: 144, y: 1300), size: 64)
        guard let image = bitmap.makeImage() else { return Data() }
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data),
            let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { return Data() }
        context.beginPDFPage(nil)
        context.draw(image, in: box)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    private static func draw(_ text: String, in context: CGContext, at point: CGPoint, size: CGFloat) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributed = CFAttributedStringCreate(
            nil, text as CFString,
            [
                kCTFontAttributeName: font,
                kCTForegroundColorFromContextAttributeName: true,
            ] as CFDictionary)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.textPosition = point
        if let attributed { CTLineDraw(CTLineCreateWithAttributedString(attributed), context) }
    }
}
