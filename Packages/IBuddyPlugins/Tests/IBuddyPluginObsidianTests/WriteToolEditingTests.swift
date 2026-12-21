import CryptoKit
import Foundation
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginObsidian

/// The edit tool, and what the write tools say about a vault.
extension WriteToolTests {
    // MARK: Editing

    func edit(
        _ fixture: VaultFixture, _ path: String, _ find: String, _ replace: String
    ) async throws -> ToolOutput {
        try await fixture.run(
            "edit_note", ["path": .string(path), "find": .string(find), "replace": .string(replace)],
            context: Self.context)
    }

    @Test("edit_note changes one exact passage and only that line differs")
    func editsOnce() async throws {
        let fixture = try await Self.openCopy()
        let before = try Self.text(fixture, "Finance/Contas mensais.md")

        let output = try await edit(fixture, "Finance/Contas mensais.md", "- [ ] Unimed - 14", "- [x] Unimed - 14")

        #expect(!output.isError)
        #expect(
            try Self.text(fixture, "Finance/Contas mensais.md")
                == before.replacingOccurrences(of: "- [ ] Unimed - 14", with: "- [x] Unimed - 14"))
    }

    @Test(
        "edit_note refuses a passage that is missing or occurs more than once",
        .spec("obsidian/passage-that-isn-t-unique"))
    func uniqueness() async throws {
        let fixture = try await Self.openCopy()
        let before = try Self.text(fixture, "Notes/Duplicate lines.md")

        let twice = try await edit(
            fixture, "Notes/Duplicate lines.md", "- [ ] pay the plumber", "- [x] pay the plumber")
        #expect(twice.errorText == "That text is in the note 2 times. Quote more of it.")
        let missing = try await edit(fixture, "Notes/Duplicate lines.md", "- [ ] feed the cat", "- [x] feed the cat")
        #expect(missing.errorText == "That text isn't in the note.")
        #expect(try Self.text(fixture, "Notes/Duplicate lines.md") == before)
    }

    @Test("an empty replacement removes a whole line and nothing less")
    func removal() async throws {
        let fixture = try await Self.openCopy()
        let destructive = try await fixture.tool("edit_note").isDestructive(
            for: .object(["path": .string("x"), "find": .string("y"), "replace": .string("")]))
        #expect(destructive)

        let part = try await edit(fixture, "Finance/Contas mensais.md", "Unimed", "")
        #expect(part.isError)
        let output = try await edit(fixture, "Finance/Contas mensais.md", "- [ ] Unimed - 14", "")
        #expect(!output.isError)
        let after = try Self.text(fixture, "Finance/Contas mensais.md")
        #expect(!after.contains("Unimed") && after.contains("- [ ] Internet - 20\n"))
    }

    @Test("a change between approval and run writes nothing", .spec("obsidian/note-changed-after-approval"))
    func changedAfterApproval() async throws {
        let fixture = try await Self.openCopy()
        let tool = try await fixture.tool("edit_note")
        let arguments: JSONValue = .object([
            "path": .string("Finance/Contas mensais.md"), "find": .string("- [ ] Unimed - 14"),
            "replace": .string("- [x] Unimed - 14"),
        ])
        // The user is shown the change, which is there exactly once.
        let shown = try await tool.confirmation(for: arguments, context: Self.context)?.summary
        // Meanwhile the line is changed in Obsidian.
        var text = try Self.text(fixture, "Finance/Contas mensais.md")
        text = text.replacingOccurrences(of: "- [ ] Unimed - 14", with: "- [ ] Unimed - 15")
        try Data(text.utf8).write(to: fixture.root.appending(path: "Finance/Contas mensais.md"))

        let output = try await tool.run(arguments, Self.context.approving(shown))

        #expect(output.errorText == "The note changed in Obsidian. Nothing was written.")
        #expect(try Self.text(fixture, "Finance/Contas mensais.md") == text)
    }

    @Test("a tool that runs without the text the user approved writes nothing")
    func neverApproved() async throws {
        let fixture = try await Self.openCopy()
        let before = try Self.fingerprint(fixture.root)
        for (name, arguments) in [
            ("add_to_note", ["note": JSONValue.string("Senhas"), "text": .string("- x")]),
            (
                "edit_note",
                [
                    "path": .string("Finance/Contas mensais.md"), "find": .string("- [ ] Unimed - 14"),
                    "replace": .string("x"),
                ]
            ),
        ] {
            let output = try await fixture.run(name, arguments, context: Self.context, approving: false)
            #expect(output.errorText == WriteTools.changedMessage, "\(name)")
        }
        #expect(try Self.fingerprint(fixture.root) == before)
    }

    @Test("a note made in Obsidian after the question turns the approved \"create\" into a refusal")
    func createdMeanwhile() async throws {
        let fixture = try await Self.openCopy()
        let tool = try await fixture.tool("add_to_note")
        let arguments: JSONValue = .object(["note": .string("Fresh idea"), "text": .string("- mine")])
        let shown = try await tool.confirmation(for: arguments, context: Self.context)?.summary
        #expect(shown == "Create the note Fresh idea with: “- mine”")
        try Data("# Written in Obsidian\n".utf8).write(to: fixture.root.appending(path: "Fresh idea.md"))

        let output = try await tool.run(arguments, Self.context.approving(shown))

        #expect(output.errorText == WriteTools.changedMessage)
        #expect(try Self.text(fixture, "Fresh idea.md") == "# Written in Obsidian\n")
    }

    @Test("with one vault connected the vault argument is ignored, whatever the model fills in")
    func vaultArgumentIgnored() async throws {
        let fixture = try await Self.openCopy()
        for name in ["Obsidian", "Work", "personal"] {
            let output = try await fixture.run(
                "add_to_note", ["note": .string("Senhas"), "text": .string("- \(name)"), "vault": .string(name)],
                context: Self.context)
            #expect(!output.isError, "\(name): \(output.jsonText)")
        }
        #expect(try Self.text(fixture, "Notes/Senhas.md").hasSuffix("- Obsidian\n- Work\n- personal\n"))
    }

    @Test("a vault name matches whatever the case and the accents")
    func vaultNameMatching() async throws {
        let fixture = try await Self.openCopy()
        let second = fixture.base.appending(path: "Café")
        try FileManager.default.createDirectory(
            at: second.appending(path: ".obsidian"), withIntermediateDirectories: true)
        _ = try await fixture.connector.connect(folder: second)
        let output = try await fixture.run(
            "add_to_note", ["note": .string("Plan"), "text": .string("- y"), "vault": .string("CAFE")],
            context: Self.context)
        #expect(!output.isError && output.object["created"]?.boolValue == true)
        #expect(FileManager.default.fileExists(atPath: second.appending(path: "Plan.md").path))
    }

    @Test("removing most of a passage is destructive too")
    func shrinkingIsDestructive() async throws {
        let fixture = try await Self.openCopy()
        let tool = try await fixture.tool("edit_note")
        func destructive(_ find: String, _ replace: String) -> Bool {
            tool.isDestructive(for: .object(["find": .string(find), "replace": .string(replace)]))
        }
        #expect(destructive("a long passage with many words", "a"))
        #expect(!destructive("a long passage with many words", "a long passage"))
        #expect(!destructive("- [ ] Unimed - 14", "- [x] Unimed - 14"))
        #expect(destructive("x", ""))
    }

    @Test("control characters and bidirectional overrides are shown, and long runs of blank lines are collapsed")
    func summariesShowWhatIsHidden() async throws {
        let fixture = try await Self.openCopy()
        let tool = try await fixture.tool("add_to_note")
        let text = "pay \u{202E}evil\u{202C} now\u{0007}\n\n\n\n\nlater"
        let shown = try await tool.confirmation(
            for: .object(["note": .string("Senhas"), "text": .string(text)]), context: Self.context)?.summary
        #expect(shown == "Add to Senhas: “pay ⟨U+202E⟩evil⟨U+202C⟩ now⟨U+0007⟩\n\n\nlater”")
        // The note itself gets the text as it was written.
        _ = try await fixture.run(
            "add_to_note", ["note": .string("Senhas"), "text": .string(text)], context: Self.context)
        #expect(try Self.text(fixture, "Notes/Senhas.md").contains("\u{202E}evil"))
    }

    @Test("with several vaults connected the confirmation names the vault")
    func namesTheVault() async throws {
        let fixture = try await Self.openCopy()
        let second = fixture.base.appending(path: "Work")
        try FileManager.default.createDirectory(
            at: second.appending(path: ".obsidian"), withIntermediateDirectories: true)
        _ = try await fixture.connector.connect(folder: second)
        let tool = try await fixture.tool("add_to_note")
        let shown = try await tool.confirmation(
            for: .object(["note": .string("Senhas"), "text": .string("- x"), "vault": .string("Personal")]),
            context: Self.context)
        #expect(shown?.summary == "Add to Senhas: “- x” (vault: Personal)")
        #expect(shown?.details?.form?.readOnly.map(\.label) == ["Note", "Vault"])
        let other = try await tool.confirmation(
            for: .object(["note": .string("Plan"), "text": .string("- y"), "vault": .string("WORK")]),
            context: Self.context)
        #expect(other?.summary == "Create the note Plan with: “- y” (vault: Work)")
        // With several vaults, a call names one of them: no name, or one that matches none, is refused.
        for name in [nil, "Obsidian", "Home"] {
            var arguments: [String: JSONValue] = ["note": .string("Senhas"), "text": .string("- x")]
            if let name { arguments["vault"] = .string(name) }
            let refused = try await fixture.run("add_to_note", arguments, context: Self.context)
            #expect(
                refused.errorText?.contains("Personal, Work") == true
                    || refused.errorText?.contains("Work, Personal") == true, "\(name ?? "none")")
        }
    }
}
