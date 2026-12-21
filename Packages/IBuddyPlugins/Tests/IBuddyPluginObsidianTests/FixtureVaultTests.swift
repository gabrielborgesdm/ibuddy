import Foundation
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginObsidian

/// The synthetic multilingual vault in `Evals/fixtures/vault`, read the way the app reads a real one.
///
/// Every note, PDF and picture in it is invented (`scripts/fixture-vault/make-fixture-vault.swift` writes the
/// generated ones).
@Suite("Fixture vault")
struct FixtureVaultTests {
    static let vault = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Evals/fixtures/vault", directoryHint: .isDirectory)

    /// The vault is read-only for the tests: they open it where it is, and the engine and caches go to a temporary
    /// folder.
    static func open() async throws -> VaultFixture {
        let base = FileManager.default.temporaryDirectory.appending(path: "fixture-vault-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return try await VaultFixture.open(root: vault, outside: base, base: base)
    }

    private func titles(of output: ToolOutput) -> [String] {
        (output.object["results"]?.arrayValue ?? []).compactMap { $0.objectValue?["title"]?.stringValue }
    }

    @Test("the fixture vault exists and is a vault")
    func exists() {
        #expect(
            FileManager.default.fileExists(atPath: Self.vault.appending(path: ".obsidian").path(percentEncoded: false)))
    }

    @Test("a note is found in each language")
    func languages() async throws {
        let fixture = try await Self.open()
        for (query, title) in [
            ("lemon zest glaze", "Lemon Bread"), ("polvilho azedo queijo", "Pão de Queijo"),
            ("Alhambra entradas", "Plan de viaje a Granada"), ("浅草 美術館", "東京の旅行計画"),
            ("سوق السمك", "خطة السفر"),
        ] {
            let output = try await fixture.run("search_notes", ["query": .string(query)])
            #expect(titles(of: output).contains(title), "“\(query)” should find \(title), found \(titles(of: output))")
        }
    }

    @Test("dot folders and comments are not searched")
    func skipped() async throws {
        let fixture = try await Self.open()
        for query in ["walrus council", "pelican ledger", "marmalade-comment"] {
            let output = try await fixture.run("search_notes", ["query": .string(query)])
            #expect(!output.jsonText.contains("walrus council"))
            #expect(!output.jsonText.contains("pelican ledger"))
            #expect(!output.jsonText.contains("marmalade-comment"))
        }
    }

    @Test("a text PDF is searchable by page")
    func pdf() async throws {
        let fixture = try await Self.open()
        let output = try await fixture.run("search_notes", ["query": .string("kettle warranty claim code")])
        let text = output.jsonText
        #expect(text.contains("receipt"))
        #expect(text.contains("KT-7719-ZX"))
    }

    @Test(
        "text in a picture and in a scanned PDF is read by OCR",
        .disabled(
            if: ProcessInfo.processInfo.environment["CI"] != nil,
            "The CI virtual machine can't compile the text-recognition model; this runs on a real Mac"))
    func ocr() async throws {
        let fixture = try await Self.open()
        let picture = try await fixture.run("search_notes", ["query": .string("ship the beta in May")])
        #expect(picture.jsonText.contains("whiteboard"))
        let scan = try await fixture.run("search_notes", ["query": .string("heating inspection 9 April")])
        #expect(scan.jsonText.contains("scanned-letter"))
    }

    @Test("the 40-column table and the 500-line code block come back as cards")
    func bigBlocks() async throws {
        let fixture = try await Self.open()
        let table = try await fixture.run(
            "read_note", ["path": .string("Projects/Wide Table.md"), "block_kind": .string("table")])
        #expect(!table.attachments.isEmpty)
        let code = try await fixture.run(
            "read_note", ["path": .string("Projects/Garden Sensor.md"), "block_kind": .string("code")])
        #expect(!code.attachments.isEmpty)
    }

    @Test("a note with Windows line endings and one with an 80-character title can be read")
    func awkwardNotes() async throws {
        let fixture = try await Self.open()
        let windows = try await fixture.run("read_note", ["path": .string("Daily/2026-03-15.md")])
        #expect(windows.errorText == nil)
        #expect(windows.jsonText.contains("CRLF"))
        #expect(!windows.jsonText.contains("\\r"))
        let long = try await fixture.run("search_notes", ["query": .string("quokka")])
        #expect(titles(of: long).contains { $0.count == 80 })
    }

    @Test("an unresolved link does not stop the note from being read")
    func unresolvedLink() async throws {
        let fixture = try await Self.open()
        let output = try await fixture.run("read_note", ["path": .string("Welcome.md")])
        #expect(output.errorText == nil)
        #expect(output.jsonText.contains("Missing Note"))
    }

    @Test("the vault is left as it was")
    func untouched() async throws {
        let before = try Self.listing()
        let fixture = try await Self.open()
        _ = try await fixture.run("search_notes", ["query": .string("tomato")])
        #expect(try Self.listing() == before)
    }

    private static func listing() throws -> [String] {
        let manager = FileManager.default
        let paths = try manager.subpathsOfDirectory(atPath: vault.path(percentEncoded: false)).sorted()
        return try paths.map { path in
            let attributes = try manager.attributesOfItem(
                atPath: vault.appending(path: path).path(percentEncoded: false))
            return "\(path) \(attributes[.size] ?? 0) \(attributes[.modificationDate] ?? "")"
        }
    }
}
