import Foundation
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginObsidian

@Suite("Obsidian tools")
struct ToolTests {
    @Test("the plugin follows the plugin contract")
    func contract() async {
        await PluginContract.verify(PluginRegistration(ObsidianPlugin.self))
    }

    @Test("the two search tools only read, and their results are untrusted")
    func readOnly() async throws {
        let tools = await ObsidianPlugin(context: TestPluginContext()).tools().filter {
            ["read_note", "search_notes"].contains($0.name)
        }

        #expect(tools.count == 2)
        #expect(tools.allSatisfy { $0.effect == .read && $0.trust == .untrusted })
    }

    @Test(
        "with no vault connected the tools say so and offer to open Sources",
        .spec("obsidian/asking-about-notes-with-no-vault-connected"))
    func noVault() async throws {
        let fixture = try await VaultFixture.make(connect: false)

        for name in ["search_notes", "read_note"] {
            let output = try await fixture.run(name, ["query": .string("x"), "path": .string("x.md")])
            #expect(output.errorText?.contains("No Obsidian vault is connected") == true)
            #expect(output.actions == [.openSources])
        }
    }

    @Test("a folder without .obsidian is not a vault", .spec("obsidian/not-a-vault"))
    func notAVault() async throws {
        let fixture = try await VaultFixture.make(connect: false)
        let plain = fixture.root.deletingLastPathComponent().appending(path: "Plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)

        let error = try await #require(throws: SourceConnectionError.self) {
            _ = try await fixture.connector.connect(folder: plain)
        }

        #expect(error.message == "This folder isn't an Obsidian vault" && error.choices.isEmpty)
        #expect(await fixture.context.knowledge.sourceIDs().isEmpty)
        #expect(await fixture.context.files.grantedFolderIDs().isEmpty)
    }

    @Test(
        "a folder with several vaults offers each, and choosing one connects it from the same folder",
        .spec("obsidian/folder-with-several-vaults"))
    func severalVaults() async throws {
        let fixture = try await VaultFixture.make(connect: false)
        let parent = fixture.root.deletingLastPathComponent().appending(path: "Obsidian")
        for name in ["Work", "Home"] {
            try FileManager.default.createDirectory(
                at: parent.appending(path: "\(name)/.obsidian"), withIntermediateDirectories: true)
        }

        let error = try await #require(throws: SourceConnectionError.self) {
            _ = try await fixture.connector.connect(folder: parent)
        }
        #expect(error.message == "This folder holds several vaults. Choose one:")
        #expect(error.choices.sorted() == ["Home", "Work"])
        #expect(await fixture.context.files.grantedFolderIDs().isEmpty)

        let id = try await fixture.connector.choose("Work", in: parent, replacing: nil)

        #expect(await fixture.context.files.grantedFolderIDs() == [id])
        #expect(await fixture.context.knowledge.sourceIDs() == [id])
    }

    @Test("search_notes finds a passage and cites its note")
    func search() async throws {
        let fixture = try await VaultFixture.make()

        let output = try await fixture.run("search_notes", ["query": .string("return flight March")])

        let results = try #require(output.object["results"]?.arrayValue)
        let first = try #require(results.first)
        #expect(first["title"]?.stringValue == "Lisbon trip")
        #expect(first["path"]?.stringValue == "Trips/Lisbon trip.md")
        #expect(first["text"]?.stringValue?.contains("14 March") == true)
        #expect(first["link"]?.stringValue == "ibuddy-source://k1")
        let citation = try #require(output.citations.first)
        #expect(citation.key == "k1" && citation.kind == .note && citation.documentID == "Trips/Lisbon trip.md")
        #expect(output.wordsOnlyReason == .modelNotDownloaded, "No search model in this test")
        #expect(output.object["searched_by_words_only"]?.stringValue != nil)
        #expect(output.attachments.isEmpty, "A search returns no card")
    }

    @Test("search_notes limits to a kind of block and a folder")
    func searchFilters() async throws {
        let fixture = try await VaultFixture.make()

        let tables = try await fixture.run(
            "search_notes", ["query": .string("Hotel"), "block_kind": .string("table")])
        let wrongFolder = try await fixture.run(
            "search_notes", ["query": .string("Hotel"), "folder": .string("Daily")])

        #expect(tables.object["results"]?.arrayValue?.first?["block"]?.stringValue == "table")
        #expect(wrongFolder.object["count"]?.numberValue == 0)
    }

    @Test("read_note returns a section, and its tasks")
    func readSections() async throws {
        let fixture = try await VaultFixture.make()

        let section = try await fixture.run(
            "read_note", ["path": .string("Trips/Lisbon trip.md"), "section": .string("Budget")])
        let tasks = try await fixture.run(
            "read_note", ["path": .string("Trips/Lisbon trip.md"), "block_kind": .string("task")])

        let text = try #require(section.object["text"]?.stringValue)
        #expect(text.contains("## Budget") && text.contains("| Hotel | 400 |"))
        #expect(!text.contains("Passport"))
        #expect(tasks.object["text"]?.stringValue?.contains("[x] Passport") == true)
        #expect(section.citations.first?.section == "Budget")
    }

    @Test("read_note finds a note by its name alone")
    func readByName() async throws {
        let fixture = try await VaultFixture.make()

        let output = try await fixture.run("read_note", ["path": .string("rent 2026")])

        #expect(output.object["path"]?.stringValue == "Rent 2026.md")
    }

    @Test("an unknown section lists the note's sections")
    func unknownSection() async throws {
        let fixture = try await VaultFixture.make()

        let output = try await fixture.run(
            "read_note", ["path": .string("Trips/Lisbon trip.md"), "section": .string("Nothing")])

        #expect(output.errorText?.contains("Budget") == true)
    }

    @Test("asking for the tables returns a card with the table's first rows")
    func tableCard() async throws {
        let fixture = try await VaultFixture.make()

        let output = try await fixture.run(
            "read_note", ["path": .string("Trips/Lisbon trip.md"), "block_kind": .string("table")])

        let card = try #require(output.attachments.first)
        #expect(card.kind == "obsidian.note")
        let content = NoteCards.content(of: card.payload)
        guard case .table(_, let table)? = content.blocks.first else {
            Issue.record("The card has no table")
            return
        }
        #expect(table.header == ["Item", "Cost"] && table.rows.first == ["Hotel", "400"] && table.totalRows == 2)
        #expect(content.sourceID == "k1", "The agent rewrites the key to an id the turn issued")
    }

    @Test("a note with eight pictures returns four to the model and eight in the card")
    func pictures() async throws {
        let fixture = try await VaultFixture.make()

        let output = try await fixture.run("read_note", ["path": .string("Pictures.md")])

        #expect(output.images.count == 4)
        #expect(output.object["more_images"]?.numberValue == 4)
        let card = try #require(output.attachments.first)
        #expect(NoteCards.content(of: card.payload).images.count == 8)
        #expect(output.images.allSatisfy { $0.context == "Pictures" })
    }

    @Test("a path outside the vault is refused, whatever way it is written")
    func outsideVault() async throws {
        let fixture = try await VaultFixture.make()

        for path in ["../Outside/secret.md", "Trips/../../Outside/secret.md", "/etc/hosts", "~/secret.md"] {
            let output = try await fixture.run("read_note", ["path": .string(path)])
            #expect(output.isError, "\(path) must be refused")
            #expect(!(output.forModel.stringValue ?? "").contains("secret text"))
            #expect(!"\(output.object)".contains("secret text outside"))
        }
    }

    @Test("a symlink that leaves the vault is not read")
    func symlinkOut() async throws {
        let fixture = try await VaultFixture.make()

        for path in ["escape.md", "Escape folder/secret.md"] {
            let output = try await fixture.run("read_note", ["path": .string(path)])
            #expect(output.isError, "\(path) must not be read")
            #expect(!"\(output.object)".contains("secret text outside"))
        }
        let search = try await fixture.run("search_notes", ["query": .string("secret text outside")])
        #expect(!"\(search.object)".contains("secret text outside"), "Nothing outside the vault was indexed")
    }

    @Test(
        "connecting, searching and reading never change the vault",
        .spec("obsidian/indexing-leaves-the-vault-untouched"))
    func vaultUntouched() async throws {
        let fixture = try await VaultFixture.make(connect: false)
        let before = try Self.snapshot(of: fixture.root)
        let contents = try WriteToolTests.fingerprint(fixture.root)

        _ = try await fixture.connector.connect(folder: fixture.root)
        await fixture.engine.waitForIdle()
        _ = try await fixture.run("search_notes", ["query": .string("lease")])
        _ = try await fixture.run("read_note", ["path": .string("Rent 2026.md")])

        #expect(try Self.snapshot(of: fixture.root) == before, "Same files, sizes and modification dates")
        #expect(try WriteToolTests.fingerprint(fixture.root) == contents, "Same contents")
    }

    /// The path, size and modification date of every file under `folder`, for comparing before and after.
    private static func snapshot(of folder: URL) throws -> [String] {
        let fm = FileManager.default
        let paths = try #require(fm.subpathsOfDirectory(atPath: folder.path(percentEncoded: false)) as [String]?)
        return try paths.sorted().map { path in
            let attributes = try fm.attributesOfItem(atPath: folder.appending(path: path).path(percentEncoded: false))
            let date = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(path)|\(attributes[.size] ?? 0)|\(date)"
        }
    }

    @Test(
        "the status line names the note being read, in full for an 80-character title",
        .spec("chat/status-while-reading-a-long-titled-note"))
    func statusLine() async throws {
        let tool = try #require(
            await ObsidianPlugin(context: TestPluginContext()).tools().first { $0.name == "read_note" })
        let long = String(repeating: "Very long note title ", count: 4)

        let title = tool.progressTitle(for: .object(["path": .string("Folder/\(long).md")]))
        #expect(long.trimmingCharacters(in: .whitespaces).count >= 80, "A title as long as the scenario's")

        #expect(title == "Reading \(long)…")
        #expect(
            await ObsidianPlugin(context: TestPluginContext()).tools().first { $0.name == "search_notes" }?
                .progressTitle
                == "Searching your notes…")
    }
}
