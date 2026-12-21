import CryptoKit
import Foundation
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginObsidian

/// The write tools on a temporary copy of the synthetic fixture vault.
///
/// The copy is of `Evals/fixtures/vault`, through the real
/// file access and the real retrieval engine. The fixture itself is never written to.
@Suite("Obsidian write tools")
struct WriteToolTests {
    // MARK: Setup

    /// Monday 21 December 2026, 08:05 in Lisbon.
    static var context: ToolContext {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon") ?? .gmt
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 8, minute: 5)) ?? .now
        return ToolContext(
            date: date, timeZone: calendar.timeZone, locale: Locale(identifier: "en_US"))
    }

    /// Copies the fixture vault into a temporary folder and connects the plugin to the copy.
    static func openCopy(adjusting: @Sendable (URL) throws -> Void = { _ in }) async throws -> VaultFixture {
        let base = FileManager.default.temporaryDirectory.appending(path: "write-tools-\(UUID().uuidString)")
        let root = base.appending(path: "Personal")
        let outside = base.appending(path: "Outside")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: FixtureVaultTests.vault, to: root)
        try Data("secret text outside the vault".utf8).write(to: outside.appending(path: "secret.md"))
        try adjusting(root)
        return try await VaultFixture.open(root: root, outside: outside, base: base)
    }

    static func text(_ fixture: VaultFixture, _ path: String) throws -> String {
        try String(contentsOf: fixture.root.appending(path: path), encoding: .utf8)
    }

    /// A hash of every file in `root`, by relative path.
    static func fingerprint(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey]
        let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys))
        for case let url as URL in walker where (try? url.resourceValues(forKeys: Set(keys)).isRegularFile) == true {
            // The enumerator spells the folder with /private; the path after the folder's name is the same.
            let relative = url.path.components(separatedBy: "/\(root.lastPathComponent)/").dropFirst().joined(
                separator: "/")
            result[relative] = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        }
        return result
    }

    func add(
        _ fixture: VaultFixture, note: String, text: String, heading: String? = nil
    ) async throws -> ToolOutput {
        var arguments: [String: JSONValue] = ["note": .string(note), "text": .string(text)]
        if let heading { arguments["heading"] = .string(heading) }
        return try await fixture.run("add_to_note", arguments, context: Self.context)
    }

    // MARK: Contract

    @Test("the write tools are writes that are never always-allowable, and the read tools stay reads")
    func effects() async throws {
        let tools = await ObsidianPlugin(context: TestPluginContext()).tools()
        #expect(
            tools.map(\.name).sorted() == ["add_to_note", "edit_note", "read_note", "save_to_vault", "search_notes"])
        for tool in tools where ["add_to_note", "edit_note", "save_to_vault"].contains(tool.name) {
            #expect(tool.effect == .write && !tool.alwaysAllowable, "\(tool.name)")
        }
        for tool in tools where ["read_note", "search_notes"].contains(tool.name) {
            #expect(tool.effect == .read && tool.alwaysAllowable)
        }
    }

    @Test("the fixture vault itself is never written to")
    func fixtureUntouched() async throws {
        let before = try Self.fingerprint(FixtureVaultTests.vault)
        let fixture = try await Self.openCopy()
        _ = try await add(fixture, note: "Senhas", text: "- test: 123")
        #expect(try Self.fingerprint(FixtureVaultTests.vault) == before)
    }

    // MARK: Adding

    @Test("add_to_note appends at the end and changes nothing else")
    func appendAtEnd() async throws {
        let fixture = try await Self.openCopy()
        let before = try Self.text(fixture, "Notes/Senhas.md")
        let others = try Self.fingerprint(fixture.root).filter { $0.key != "Notes/Senhas.md" }

        let output = try await add(fixture, note: "Senhas", text: "- test: 123")

        #expect(!output.isError && output.object["created"]?.boolValue == false)
        #expect(try Self.text(fixture, "Notes/Senhas.md") == before + "- test: 123\n")
        let after = try Self.fingerprint(fixture.root).filter { $0.key != "Notes/Senhas.md" }
        let changed = Set(after.keys).symmetricDifference(others.keys).union(
            after.filter { others[$0.key] != $0.value }.keys)
        #expect(changed.isEmpty, "changed: \(changed)")
    }

    @Test("add_to_note adds at the end of a section, before the next heading", .spec("obsidian/adding-under-a-heading"))
    func underHeading() async throws {
        let fixture = try await Self.openCopy()

        _ = try await add(fixture, note: "Weekend away", text: "- [ ] Adapter", heading: "Packing")

        let text = try Self.text(fixture, "Weekend/Weekend away.md")
        #expect(text.contains("- [x] Raincoat\n- [ ] Sandals\n- [ ] Adapter\n\n## Budget"))
        // A heading that isn't there is added at the end, with the text under it.
        _ = try await add(fixture, note: "Weekend away", text: "- Sunscreen", heading: "## Shopping")
        #expect(
            try Self.text(fixture, "Weekend/Weekend away.md").hasSuffix(
                "| Guesthouse | 90 |\n\n## Shopping\n\n- Sunscreen\n"))
    }

    @Test("add_to_note creates a missing note in the vault's folder for new notes", .spec("obsidian/creating-a-note"))
    func createsNote() async throws {
        let fixture = try await Self.openCopy()
        let output = try await add(fixture, note: "test 123", text: "a = F / m")
        #expect(output.object["created"]?.boolValue == true)
        #expect(try Self.text(fixture, "test 123.md") == "a = F / m\n")

        let inbox = try await Self.openCopy { root in
            try Data(
                #"{"attachmentFolderPath":"Attachments","newFileLocation":"folder","newFileFolderPath":"Inbox"}"#.utf8
            )
            .write(to: root.appending(path: ".obsidian/app.json"))
        }
        _ = try await add(inbox, note: "test 123", text: "a = F / m")
        #expect(try Self.text(inbox, "Inbox/test 123.md") == "a = F / m\n")
    }

    @Test(
        "add_to_note makes today's daily note from the template", .spec("obsidian/adding-a-task-to-today-s-daily-note"))
    func dailyNote() async throws {
        let fixture = try await Self.openCopy()

        let output = try await add(fixture, note: "daily", text: "- [ ] Renew my passport")

        #expect(output.object["path"]?.stringValue == "Daily/2026-12-21.md")
        let text = try Self.text(fixture, "Daily/2026-12-21.md")
        #expect(text.hasPrefix("# 2026-12-21\n\nWritten on Monday, 21 December 2026 at 08:05.\n"))
        #expect(text.hasSuffix("## Log\n\n- [ ] Renew my passport\n"))
        // The second time adds to the note that now exists.
        _ = try await add(fixture, note: "daily", text: "- [ ] Book the dentist")
        #expect(
            try Self.text(fixture, "Daily/2026-12-21.md").hasSuffix("- [ ] Renew my passport\n- [ ] Book the dentist\n")
        )
    }

    @Test("a note keeps its line endings and the text goes in with them")
    func keepsLineEndings() async throws {
        let fixture = try await Self.openCopy { root in
            try Data("# Old\r\n\r\n- one\r\n".utf8).write(to: root.appending(path: "Notes/Senhas.md"))
        }
        _ = try await add(fixture, note: "Senhas", text: "- two\n- three")
        #expect(try Self.text(fixture, "Notes/Senhas.md") == "# Old\r\n\r\n- one\r\n- two\r\n- three\r\n")
    }

    @Test("what was written is found by the next search", .spec("knowledge/a-write-is-found-right-away"))
    func reindexed() async throws {
        let fixture = try await Self.openCopy()
        _ = try await add(fixture, note: "Senhas", text: "- the quokka vault: 777")
        let found = try await fixture.run("search_notes", ["query": .string("quokka vault")])
        #expect(found.jsonText.contains("quokka"))
        let created = try await add(fixture, note: "Zebra crossing", text: "A note about narwhals.")
        #expect(created.object["created"]?.boolValue == true)
        let again = try await fixture.run("search_notes", ["query": .string("narwhals")])
        #expect(again.jsonText.contains("Zebra crossing"))
    }

    // MARK: Safety

    @Test(
        "a path outside the vault, a symlink out and a hidden folder are refused, and nothing is written",
        .spec("security/path-outside-the-vault"))
    func outsideRefused() async throws {
        let fixture = try await Self.openCopy()
        try FileManager.default.createSymbolicLink(
            at: fixture.root.appending(path: "escape.md"),
            withDestinationURL: fixture.outside.appending(path: "secret.md"))
        try FileManager.default.createSymbolicLink(
            at: fixture.root.appending(path: "Escape folder"), withDestinationURL: fixture.outside)
        let secret = try String(contentsOf: fixture.outside.appending(path: "secret.md"), encoding: .utf8)
        let before = try Self.fingerprint(fixture.root)

        for note in [
            "../Outside/secret.md", "/etc/hosts.md", "escape.md", "Escape folder/new.md", ".obsidian/app",
            ".trash/gone.md",
        ] {
            let output = try await add(fixture, note: note, text: "pwned")
            #expect(output.isError, "\(note) should be refused: \(output.jsonText)")
        }
        let edited = try await edit(fixture, "../Outside/secret.md", "secret", "pwned")
        #expect(edited.isError)
        #expect(try String(contentsOf: fixture.outside.appending(path: "secret.md"), encoding: .utf8) == secret)
        #expect(!FileManager.default.fileExists(atPath: fixture.outside.appending(path: "new.md").path))
        #expect(try Self.fingerprint(fixture.root) == before)
    }
}
