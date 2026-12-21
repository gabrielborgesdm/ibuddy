import CryptoKit
import Foundation
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginObsidian

/// A vault whose conversation holds some photos.
struct SavingFixture {
    let fixture: VaultFixture
    let context: ToolContext
    let files: [ConversationFile]
    let reader: FakeConversationFiles
}

/// The save tool, and the words of every write tool.
extension WriteToolTests {
    // MARK: Saving a file

    /// A vault whose conversation holds the given photos.
    ///
    /// The files are in `conversation`.
    private func savingFixture(
        _ photos: [(name: String, bytes: Data)], adjusting: @Sendable (URL) throws -> Void = { _ in }
    ) async throws -> SavingFixture {
        let conversation = UUID()
        let reader = FakeConversationFiles()
        let base = FileManager.default.temporaryDirectory.appending(path: "write-tools-\(UUID().uuidString)")
        let root = base.appending(path: "Personal")
        let outside = base.appending(path: "Outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: FixtureVaultTests.vault, to: root)
        try adjusting(root)
        let fixture = try await VaultFixture.open(root: root, outside: outside, base: base, conversationFiles: reader)
        let files = photos.map {
            reader.add($0.name, bytes: $0.bytes, to: conversation, includesLocation: true)
        }
        let context = ToolContext(
            date: Self.context.date, timeZone: Self.context.timeZone, locale: Self.context.locale,
            conversationID: conversation, conversationFiles: files.reversed())
        return SavingFixture(fixture: fixture, context: context, files: files, reader: reader)
    }

    @Test(
        "save_to_vault names a file -1 when the name is taken and embeds it with the vault's link style",
        .spec("obsidian/saving-a-photo-to-a-note"))
    func savesPhoto() async throws {
        let bytes = try VaultFixture.png(color: 0.3)
        let saved = try await savingFixture([("whiteboard.png", bytes)])
        let (fixture, context, files) = (saved.fixture, saved.context, saved.files)
        let arguments: [String: JSONValue] = [
            "attachment": .string(files[0].shortID), "note": .string("Weekend away"), "heading": .string("Packing"),
        ]

        let output = try await fixture.run("save_to_vault", arguments, context: context)

        #expect(!output.isError && output.object["file"]?.stringValue == "Attachments/whiteboard-1.png")
        #expect(try Data(contentsOf: fixture.root.appending(path: "Attachments/whiteboard-1.png")) == bytes)
        #expect(
            try Self.text(fixture, "Weekend/Weekend away.md").contains(
                "- [ ] Sandals\n\n![[whiteboard-1.png]]\n\n## Budget"))

        // Again: -2. And with Markdown links, the embed is a Markdown image with its path.
        let again = try await savingFixture([("my photo.png", bytes)]) { root in
            try Data(#"{"attachmentFolderPath":"Attachments","useMarkdownLinks":true}"#.utf8)
                .write(to: root.appending(path: ".obsidian/app.json"))
        }
        let (markdown, markdownContext) = (again.fixture, again.context)
        let call: [String: JSONValue] = ["attachment": .string(again.files[0].name), "note": .string("Senhas")]
        let second = try await markdown.run("save_to_vault", call, context: markdownContext)
        #expect(second.object["file"]?.stringValue == "Attachments/my photo.png")
        #expect(try Self.text(markdown, "Notes/Senhas.md").hasSuffix("![](Attachments/my%20photo.png)\n"))
        let third = try await markdown.run("save_to_vault", call, context: markdownContext)
        #expect(third.object["file"]?.stringValue == "Attachments/my photo-1.png")
    }

    @Test(
        "the confirmation shows the embed the run writes, for a photo named without an extension",
        .spec("obsidian/confirmation-for-a-photo-with-location"))
    func previewEmbedIsTheWrittenEmbed() async throws {
        let bytes = try VaultFixture.png(color: 0.2)
        let saved = try await savingFixture([("Photo 1", bytes)])
        let (fixture, context) = (saved.fixture, saved.context)
        // The chat recorded the type the photo was picked as; its bytes are a PNG.
        let reader = saved.reader
        let conversation = try #require(context.conversationID)
        let jpegRecord = reader.add(
            "Photo 2", bytes: bytes, typeIdentifier: "public.jpeg", to: conversation, includesLocation: true)
        let withRecord = ToolContext(
            date: context.date, timeZone: context.timeZone, locale: context.locale, conversationID: conversation,
            conversationFiles: [jpegRecord])
        let arguments: [String: JSONValue] = ["attachment": .string(jpegRecord.shortID), "note": .string("Senhas")]

        let tool = try await fixture.tool("save_to_vault")
        let card = try #require(try await tool.confirmation(for: .object(arguments), context: withRecord))
        let shown = try #require(card.details?.changes.last { $0.kind == .added }?.text)
        let output = try await fixture.run("save_to_vault", arguments, context: withRecord)

        #expect(!output.isError)
        #expect(shown == "![[Photo 2.png]]", "The preview names the file by its bytes, not by its recorded type")
        let written = try Self.text(fixture, "Notes/Senhas.md")
        #expect(written.contains(shown), "The embed shown is the embed written")
        #expect(try Data(contentsOf: fixture.root.appending(path: "Attachments/Photo 2.png")) == bytes)
    }

    @Test(
        "save_to_vault writes the text and the embed into a new note in one call",
        .spec("obsidian/new-note-with-text-and-a-photo-sent-earlier"),
        .spec("obsidian/confirmation-for-a-photo-with-location"),
        .spec("security/original-saved-with-its-location"))
    func savesWithText() async throws {
        let bytes = try VaultFixture.png(color: 0.6)
        let saved = try await savingFixture([("IMG_1234.png", bytes)])
        let (fixture, context, files) = (saved.fixture, saved.context, saved.files)
        let arguments: [String: JSONValue] = [
            "attachment": .string(files[0].shortID), "note": .string("teste 123"), "text": .string("teste 123"),
            "vault": .string("Obsidian"),
        ]

        let tool = try await fixture.tool("save_to_vault")
        let card = try #require(try await tool.confirmation(for: .object(arguments), context: context))
        #expect(card.title == "Save to Vault" && card.action == .save)
        let form = try #require(card.details?.form)
        #expect(form.files.map(\.name) == ["IMG_1234.png"])
        #expect(form.files.first?.detail == "Includes its location" && form.files.first?.size == bytes.count)
        #expect(form.fields.first?.value == "teste 123")
        #expect(card.details?.changes.isEmpty == true, "A new note is created, not changed")

        let output = try await fixture.run("save_to_vault", arguments, context: context)

        #expect(!output.isError)
        #expect(try Self.text(fixture, "teste 123.md") == "teste 123\n\n![[IMG_1234.png]]\n")
        #expect(try Data(contentsOf: fixture.root.appending(path: "Attachments/IMG_1234.png")) == bytes)
    }

    @Test(
        "save_to_vault refuses a file that isn't in this conversation, and writes nothing",
        .spec("obsidian/photo-from-another-conversation"), .spec("plugin-sdk/file-from-another-conversation"))
    func otherConversationRefused() async throws {
        let bytes = try VaultFixture.png(color: 0.1)
        let saved = try await savingFixture([("mine.png", bytes), ("also mine.png", bytes)])
        let (fixture, context, files, reader) = (saved.fixture, saved.context, saved.files, saved.reader)
        // A file another conversation holds: it is in this conversation's reader, but not among its files.
        let foreign = reader.add("secret.png", bytes: bytes, to: UUID())
        let before = try Self.fingerprint(fixture.root)

        let byID = try await fixture.run(
            "save_to_vault", ["attachment": .string(foreign.shortID), "note": .string("Senhas")], context: context)
        let byName = try await fixture.run(
            "save_to_vault", ["attachment": .string("secret.png"), "note": .string("Senhas")], context: context)
        #expect(
            byID.errorText?.contains("There is no file") == true && byID.errorText?.contains(files[0].shortID) == true)
        #expect(byName.errorText?.contains("There is no file") == true)
        #expect(try Self.fingerprint(fixture.root) == before)

        // Even a forged description of that file, listed in this very conversation's context, reads nothing: the
        // reader the approved call carries asks for the conversation the file was sent in.
        let forged = ToolContext(
            date: Self.context.date, timeZone: Self.context.timeZone, conversationID: context.conversationID,
            conversationFiles: [foreign])
        let tool = try await fixture.tool("save_to_vault")
        let call: JSONValue = .object(["attachment": .string(foreign.shortID), "note": .string("Senhas")])
        let approved = forged.approving(
            try await tool.confirmation(for: call, context: forged)?.summary, files: reader)
        let output = try await tool.run(call, approved)
        #expect(output.errorText?.contains("isn't a file in this conversation") == true)
        #expect(try Self.fingerprint(fixture.root) == before)

        // An approved call that was given no reader (a context built by hand, not by the agent) reads nothing.
        let readerless = forged.approving(try await tool.confirmation(for: call, context: forged)?.summary)
        let unreadable = try await tool.run(call, readerless)
        #expect(unreadable.errorText?.contains("isn't a file in this conversation") == true)
        // And a call that was never approved is stopped before any file is touched.
        #expect(try await tool.run(call, forged).errorText == WriteTools.changedMessage)
        #expect(try Self.fingerprint(fixture.root) == before)
    }

    @Test(
        "save_to_vault on a locked iPhone says to try again after unlocking, not that the file is missing",
        .spec("obsidian/phone-locked-while-saving"))
    func lockedDevice() async throws {
        let bytes = try VaultFixture.png(color: 0.4)
        let saved = try await savingFixture([("locked.png", bytes)])
        let (fixture, context, files, reader) = (saved.fixture, saved.context, saved.files, saved.reader)
        let before = try Self.fingerprint(fixture.root)
        let arguments: [String: JSONValue] = ["attachment": .string(files[0].shortID), "note": .string("Senhas")]

        reader.fail(with: .unavailable)
        let locked = try await fixture.run("save_to_vault", arguments, context: context)
        #expect(locked.isError)
        #expect(
            locked.errorText?.contains("can't be read while the iPhone is locked; try again after unlocking") == true)
        #expect(locked.errorText?.contains("isn't a file in this conversation") == false)
        #expect(try Self.fingerprint(fixture.root) == before, "Nothing was written")

        reader.fail(with: nil)
        #expect(try await fixture.run("save_to_vault", arguments, context: context).isError == false)
    }

    @Test("save_to_vault needs a file of the conversation")
    func needsAttachment() async throws {
        let fixture = try await Self.openCopy()
        let output = try await fixture.run(
            "save_to_vault", ["attachment": .string("zzzz"), "note": .string("Senhas")], context: Self.context)
        #expect(output.errorText?.contains("This chat has no files") == true)
        let before = try Self.fingerprint(fixture.root)
        let bytes = try VaultFixture.png(color: 0.2)
        let saved = try await savingFixture([("a.png", bytes), ("b.png", bytes)])
        let (two, context) = (saved.fixture, saved.context)
        let unknown = try await two.run(
            "save_to_vault", ["attachment": .string("nope"), "note": .string("Senhas")], context: context)
        #expect(unknown.isError)
        #expect(try Self.fingerprint(fixture.root) == before)
    }

    // MARK: Words for the user

    @Test(
        "the confirmations read exactly as the design says, and the status lines too",
        .spec("chat/status-while-writing"))
    func words() async throws {
        let fixture = try await Self.openCopy()
        let context = Self.context
        let add = try await fixture.tool("add_to_note")
        let edit = try await fixture.tool("edit_note")
        func summary(
            _ tool: any AssistantTool, _ arguments: [String: JSONValue], _ context: ToolContext = context
        ) async -> String? {
            try? await tool.confirmation(for: .object(arguments), context: context)?.summary
        }

        #expect(
            await summary(add, ["note": .string("Senhas"), "text": .string("- test: 123")])
                == "Add to Senhas: “- test: 123”")
        #expect(
            await summary(add, ["note": .string("test 123"), "text": .string("a = F / m")])
                == "Create the note test 123 with: “a = F / m”")
        #expect(
            await summary(add, ["note": .string("Inbox/test 123"), "text": .string("a = F / m")])
                == "Create the note test 123 in Inbox with: “a = F / m”")
        #expect(
            await summary(add, ["note": .string("daily"), "text": .string("- [ ] Renew my passport")])
                == "Add to today's daily note (new, from your template): “- [ ] Renew my passport”")
        #expect(
            await summary(
                add, ["note": .string("Weekend away"), "heading": .string("Packing"), "text": .string("- Adapter")])
                == "Add to Weekend away, under “Packing”: “- Adapter”")
        #expect(
            await summary(
                edit,
                [
                    "path": .string("Finance/Contas mensais.md"), "find": .string("- [ ] Unimed - 14"),
                    "replace": .string("- [x] Unimed - 14"),
                ])
                == "In Contas mensais, change “- [ ] Unimed - 14” to “- [x] Unimed - 14”")
        #expect(
            await summary(
                edit,
                [
                    "path": .string("Finance/Contas mensais.md"), "find": .string("- [ ] Unimed - 14"),
                    "replace": .string(""),
                ])
                == "In Contas mensais, remove the line “- [ ] Unimed - 14”")

        func status(_ tool: any AssistantTool, _ arguments: [String: JSONValue]) -> String? {
            tool.progressTitle(for: .object(arguments), context: context)
        }
        #expect(status(add, ["note": .string("Senhas"), "text": .string("x")]) == "Adding to Senhas…")
        #expect(status(add, ["note": .string("test 123"), "text": .string("x")]) == "Creating test 123…")
        #expect(status(add, ["note": .string("daily"), "text": .string("x")]) == "Adding to today's daily note…")
        #expect(status(edit, ["path": .string("Finance/Contas mensais.md")]) == "Changing Contas mensais…")
    }

    @Test(
        "the save tool's confirmation and status lines read exactly as the design says",
        .spec("chat/status-while-writing"))
    func savingWords() async throws {
        let fixture = try await Self.openCopy()
        let context = Self.context
        func status(_ tool: any AssistantTool, _ arguments: [String: JSONValue]) -> String? {
            tool.progressTitle(for: .object(arguments), context: context)
        }
        let save = try await fixture.tool("save_to_vault")
        let file = ConversationFile(
            id: UUID(), name: "IMG_1234.heic", typeIdentifier: "public.heic", size: 3_100_000, includesLocation: true)
        let withPhoto = ToolContext(
            date: context.date, timeZone: context.timeZone, locale: context.locale, conversationFiles: [file])
        let arguments: JSONValue = .object(["attachment": .string(file.shortID), "note": .string("Weekend away")])
        #expect(
            status(save, ["attachment": .string(file.shortID), "note": .string("Weekend away")])
                == "Saving to your vault…")
        #expect(save.progressTitle(for: arguments, context: withPhoto) == "Saving IMG_1234.heic to your vault…")
        let confirmation = try await save.confirmation(for: arguments, context: withPhoto)?.summary
        #expect(confirmation?.hasPrefix("Save the original photo IMG_1234.heic (") == true)
        #expect(confirmation?.contains("includes its location") == true)
        #expect(confirmation?.hasSuffix(") to attachments and add it to Weekend away") == true)
    }
}
