import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing
import UniformTypeIdentifiers

@testable import IBuddyServices

private let wordType = UTType("org.openxmlformats.wordprocessingml.document") ?? .data
private let sheetType = UTType("org.openxmlformats.spreadsheetml.sheet") ?? .data
private let slidesType = UTType("org.openxmlformats.presentationml.presentation") ?? .data

@Suite("Text formats")
struct PlainTextExtractionTests {
    private let extractor = DocumentTextExtractor()

    @Test("UTF-8 text is read as written")
    func utf8() async throws {
        let result = try await extractor.extract(Data("héllo wörld ✓".utf8), type: .plainText)
        #expect(result.text == "héllo wörld ✓" && result.summary.characters == 13)
    }

    @Test("UTF-16 with a byte order mark is read")
    func utf16() async throws {
        let data = try #require("naïve café".data(using: .utf16))
        #expect(try await extractor.extract(data, type: .plainText).text == "naïve café")
    }

    @Test("Latin-1 text is read, not rejected")
    func latin1() async throws {
        let data = try #require("café au lait".data(using: .isoLatin1))
        #expect(try await extractor.extract(data, type: .plainText).text == "café au lait")
    }

    @Test("binary content is rejected")
    func binary() async {
        let bytes = Data([0x00, 0x01, 0x02, 0xFF, 0xFE, 0x00, 0x10, 0x80] + Array(repeating: UInt8(0), count: 100))
        await #expect(throws: DocumentExtractionError.binary) { try await extractor.extract(bytes, type: .plainText) }
    }

    @Test("source code, JSON and CSV go through the text reader")
    func structuredText() async throws {
        #expect(try await extractor.extract(Data("{\"a\": 1}".utf8), type: .json).text == "{\"a\": 1}")
        #expect(try await extractor.extract(Data("a,b\n1,2".utf8), type: .commaSeparatedText).text == "a,b\n1,2")
        #expect(try await extractor.extract(Data("let x = 1".utf8), type: .swiftSource).text == "let x = 1")
    }

    @Test("RTF is read as plain text")
    func rtf() async throws {
        let rtf = #"{\rtf1\ansi Hello \b bold\b0  world.}"#
        #expect(try await extractor.extract(Data(rtf.utf8), type: .rtf).text.contains("Hello bold world."))
    }

    @Test("RTF keeps paragraphs, escapes and Unicode, and skips fonts and colours")
    func richRTF() async throws {
        let rtf =
            #"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}{\colortbl;\red0\green0\blue0;}\f0 First line\par Caf\'e9 \u8364? and \{braces\}\par{\*\generator Hidden;}Last}"#
        let result = try await extractor.extract(Data(rtf.utf8), type: .rtf)
        #expect(result.text == "First line\nCafé € and {braces}\nLast")
    }

    @Test("a format IBuddy doesn't read is reported as unsupported")
    func unsupported() async {
        await #expect(throws: DocumentExtractionError.unsupported) {
            try await extractor.extract(Data("x".utf8), type: UTType("com.apple.keynote.key") ?? .data)
        }
    }
}

@Suite("PDF extraction")
struct PDFExtractionTests {
    private let extractor = DocumentTextExtractor()

    @Test("a text PDF gives its pages' text with page markers")
    func textPDF() async throws {
        let pdf = Fixtures.textPDF(pages: [
            "Rent is due on the first of the month.", "Pets are not allowed in the flat.",
        ])

        let result = try await extractor.extract(pdf, type: .pdf)

        #expect(result.text.contains("--- Page 1 ---") && result.text.contains("--- Page 2 ---"))
        #expect(result.text.contains("Rent is due"))
        #expect(result.text.contains("Pets are not allowed"))
        #expect(result.summary.unit == .pages && result.summary.unitCount == 2 && !result.summary.usedOCR)
    }

    @Test(
        .spec("chat-attachments/scanned-pdf"),
        .disabled(if: isCI, "The CI virtual machine can't compile the text-recognition model; this runs on a real Mac"))
    func scannedPDF() async throws {
        let pdf = Fixtures.scannedPDF(text: "Invoice total forty two dollars")

        let result = try await extractor.extract(pdf, type: .pdf)

        let lowered = result.text.lowercased()
        #expect(result.summary.usedOCR, "A page with no text layer is read with text recognition")
        #expect(lowered.contains("invoice") && lowered.contains("total"), "The recognized words reach the model")
    }

    @Test(
        "a PDF with no text and nothing to recognize is empty",
        .disabled(if: isCI, "The CI virtual machine can't compile the text-recognition model; this runs on a real Mac"))
    func emptyPDF() async throws {
        let result = try await extractor.extract(Fixtures.textPDF(pages: [""]), type: .pdf)
        #expect(result.summary.isEmpty)
    }

    @Test("a file that isn't a PDF is unreadable")
    func notAPDF() async {
        await #expect(throws: DocumentExtractionError.unreadable) {
            try await extractor.extract(Data("%PDF-nope".utf8), type: .pdf)
        }
    }

    @Test("progress reaches 1 and cancelling stops the read")
    func progressAndCancellation() async throws {
        let pdf = Fixtures.textPDF(pages: (1...5).map { "Page number \($0) has enough words to be real text." })
        let seen = ProgressBox()
        _ = try await extractor.extract(pdf, type: .pdf) { seen.record($0) }
        #expect(seen.values.last == 1)

        let task = Task { try await extractor.extract(pdf, type: .pdf) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

final class ProgressBox: @unchecked Sendable {  // SAFETY: guarded by the lock; test helper
    private let lock = NSLock()
    private var stored: [Double] = []
    func record(_ value: Double) { lock.withLock { stored.append(value) } }
    var values: [Double] { lock.withLock { stored } }
}

@Suite("Office extraction")
struct OfficeExtractionTests {
    private let extractor = DocumentTextExtractor()

    @Test(.spec("chat-attachments/word-document"))
    func wordDocument() async throws {
        let file = Fixtures.docx(paragraphs: ["Section 1: Rent", "The tenant pays on the first.", "Section 2: Pets"])

        let result = try await extractor.extract(file, type: wordType)

        let lines = result.text.split(separator: "\n").map(String.init)
        #expect(lines == ["Section 1: Rent", "The tenant pays on the first.", "Section 2: Pets"])
    }

    @Test(.spec("chat-attachments/spreadsheet-keeps-its-structure"))
    func spreadsheet() async throws {
        let file = Fixtures.xlsx(sheets: [
            (name: "Budget", rows: [["Item", "Cost"], ["Rent", "1200"], ["Food", nil, "note"]]),
            (name: "Notes", rows: [["Remember", "the deposit"]]),
        ])

        let result = try await extractor.extract(file, type: sheetType)

        #expect(
            result.text
                == "## Sheet: Budget\nItem\tCost\nRent\t1200\nFood\t\tnote\n## Sheet: Notes\nRemember\tthe deposit\n")
        #expect(result.summary.unit == .sheets && result.summary.unitCount == 2)
    }

    @Test("slides are read in slide order, not archive order")
    func presentation() async throws {
        let file = Fixtures.pptx(slides: ["Intro", "Plan", "Budget"])

        let result = try await extractor.extract(file, type: slidesType)

        #expect(result.text == "## Slide 1\nIntro\n## Slide 2\nPlan\n## Slide 3\nBudget\n")
        #expect(result.summary.unit == .slides && result.summary.unitCount == 3)
    }

    @Test("an archive that claims to inflate far past the limit is refused before it is read")
    func zipBomb() async {
        let bomb = Fixtures.docx(
            paragraphs: ["x"],
            extra: [Fixtures.ZipEntry(name: "word/big.bin", data: Data("A".utf8), declaredSize: 80 * 1_024 * 1_024)])
        await #expect(throws: DocumentExtractionError.tooLarge) { try await extractor.extract(bomb, type: wordType) }
    }

    @Test("one entry with an extreme compression ratio is refused")
    func ratio() async {
        let bomb = Fixtures.docx(
            paragraphs: ["x"],
            extra: [Fixtures.ZipEntry(name: "word/big.bin", data: Data("A".utf8), declaredSize: 30 * 1_024 * 1_024)])
        await #expect(throws: DocumentExtractionError.tooLarge) { try await extractor.extract(bomb, type: wordType) }
    }

    @Test("an entry named ../ is never looked up, and nothing is written")
    func traversalName() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "evil-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: marker) }
        let file = Fixtures.docx(
            paragraphs: ["Fine"],
            extra: [Fixtures.ZipEntry(name: "../" + marker.lastPathComponent, data: Data("evil".utf8))])

        let result = try await extractor.extract(file, type: wordType)

        #expect(result.text == "Fine\n")
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test("an encrypted entry is reported as encrypted")
    func encrypted() async {
        let file = Fixtures.zip([Fixtures.ZipEntry(name: "word/document.xml", data: Data("x".utf8), encrypted: true)])
        await #expect(throws: DocumentExtractionError.encrypted) { try await extractor.extract(file, type: wordType) }
    }

    @Test("a password-protected Office file (an OLE container) is reported as encrypted")
    func passwordProtected() async {
        let ole = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 600)
        await #expect(throws: DocumentExtractionError.encrypted) { try await extractor.extract(ole, type: wordType) }
    }

    @Test("a truncated archive is unreadable")
    func truncated() async {
        let file = Fixtures.docx(paragraphs: ["Hello there, this is a document."])
        await #expect(throws: DocumentExtractionError.unreadable) {
            try await extractor.extract(file.prefix(file.count - 30), type: wordType)
        }
    }

    @Test("a document with no text reads as empty")
    func emptyWord() async throws {
        let result = try await extractor.extract(Fixtures.docx(paragraphs: []), type: wordType)
        #expect(result.summary.isEmpty)
    }
}
