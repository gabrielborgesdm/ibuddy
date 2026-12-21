import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginObsidian

/// What the write tools ask the user to approve (design decision 21): the card, the preview of the change, the text
/// the user edits, and the rules that keep a model's call from becoming something else.
@Suite("Obsidian write cards")
struct WriteCardTests {
    private let context = WriteToolTests.context

    private func card(
        _ fixture: VaultFixture, _ name: String, _ arguments: [String: JSONValue], context: ToolContext? = nil
    ) async throws -> ToolConfirmation {
        let tool = try await fixture.tool(name)
        return try #require(try await tool.confirmation(for: .object(arguments), context: context ?? self.context))
    }

    private func edits(_ text: String) -> ConfirmationEdits { ConfirmationEdits(values: ["text": text]) }

    private let contas = "Finance/Contas mensais.md"

    private func tick(_ replace: String = "- [x] Unimed - 14") -> [String: JSONValue] {
        ["path": .string(contas), "find": .string("- [ ] Unimed - 14"), "replace": .string(replace)]
    }

    // MARK: The cards

    @Test("adding to a note shows the note, the lines around the change and the text to edit")
    func addCard() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture, "add_to_note", ["note": .string("Senhas"), "text": .string("- test: 123")])

        #expect(card.title == "Add to Note" && card.symbol == "text.badge.plus" && card.action == .add)
        let form = try #require(card.details?.form)
        #expect(form.readOnly == [.init(label: "Note", value: "Senhas (in Notes)")])
        #expect(form.fields.map(\.kind) == [.markdown] && form.fields.first?.value == "- test: 123")
        #expect(form.fields.first?.label == "Text to add")
        #expect(
            card.details?.changes == [
                ChangeLine(.skipped), ChangeLine(.context, ""), ChangeLine(.context, "- wifi: casa-azul-42"),
                ChangeLine(.context, "- locker: 0000-demo"), ChangeLine(.added, "- test: 123"),
            ])
    }

    @Test("a change shows the line it removes and the line it adds, with three lines around them")
    func changeCard() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture, "edit_note", tick())

        #expect(card.title == "Change Note" && card.symbol == "pencil" && card.action == .change)
        #expect(
            card.details?.changes == [
                ChangeLine(.skipped), ChangeLine(.context, ""),
                ChangeLine(.context, "Contas a pagar este mês. Os valores são inventados."), ChangeLine(.context, ""),
                ChangeLine(.removed, "- [ ] Unimed - 14"), ChangeLine(.added, "- [x] Unimed - 14"),
                ChangeLine(.context, "- [x] Aluguel - 5"), ChangeLine(.context, "- [ ] Internet - 20"),
                ChangeLine(.context, "- [ ] Energia - 25"), ChangeLine(.skipped),
            ])
        #expect(card.details?.form?.fields.first?.label == "New text")
    }

    @Test(
        "a removal shows the line as removed, has no text to edit and asks with Remove",
        .spec("obsidian/removing-a-line"))
    func removeCard() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture, "edit_note", tick(""))

        #expect(card.title == "Remove from Note" && card.symbol == "minus.circle" && card.action == .remove)
        #expect(card.details?.form?.fields.isEmpty == true)
        #expect(card.details?.form?.livePreview == nil)
        #expect(card.details?.changes.filter { $0.kind == .removed } == [ChangeLine(.removed, "- [ ] Unimed - 14")])
        #expect(card.details?.changes.contains { $0.kind == .added } == false)
        let tool = try await fixture.tool("edit_note")
        #expect(tool.isDestructive(for: .object(tick(""))))
    }

    @Test("a new note has no preview, and the daily note says where it goes")
    func createCard() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture, "add_to_note", ["note": .string("test 123"), "text": .string("a = F / m")])

        #expect(card.title == "Create Note" && card.symbol == "doc.badge.plus" && card.action == .create)
        #expect(card.details?.changes.isEmpty == true)
        #expect(card.details?.form?.fields.first?.label == "Text")
        #expect(card.summary == "Create the note test 123 with: “a = F / m”")

        let heading = try await self.card(
            fixture, "add_to_note",
            ["note": .string("Weekend away"), "heading": .string("Packing"), "text": .string("- Adapter")])
        #expect(heading.details?.form?.readOnly.map(\.label) == ["Note", "Section"])
        #expect(heading.details?.form?.readOnly.last?.value == "Packing")
    }

    @Test("the preview is made again from the text the user types")
    func livePreview() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let add = try await card(fixture, "add_to_note", ["note": .string("Senhas"), "text": .string("- test: 123")])
        let live = try #require(add.details?.form?.livePreview)
        let lines = await live.lines(["text": "- Test: 123 (garage)"])
        #expect(lines.last == ChangeLine(.added, "- Test: 123 (garage)"))
        #expect(lines.filter { $0.kind == .added }.count == 1)

        let change = try await self.card(fixture, "edit_note", tick())
        let replaced = await change.details?.form?.livePreview?.lines(["text": "- [x] Unimed - 14 (paid)"])
        #expect(replaced?.contains(ChangeLine(.added, "- [x] Unimed - 14 (paid)")) == true)
        #expect(replaced?.contains(ChangeLine(.removed, "- [ ] Unimed - 14")) == true)
    }

    // MARK: What the user edits

    @Test("the text the user edited is what is written, and the model's arguments stay as they were")
    func userEditIsWritten() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let arguments: [String: JSONValue] = ["note": .string("Senhas"), "text": .string("- test: 123")]

        // The card the tool builds again with the edit says what will be written.
        let shown = try await card(
            fixture, "add_to_note", arguments, context: context.editing(edits("- Test: 123 (garage)")))
        #expect(shown.summary == "Add to Senhas: “- Test: 123 (garage)”")

        // Through the agent: the user edits and approves, the user's text is written, and the next request to the
        // model still carries the assistant's call exactly as the model made it.
        let presenter = RecordingConfirmationPresenter(
            answers: [.approveEdited(edits("- Test: 123 (garage)"), alwaysAllow: false)])
        let provider = MockProvider(responses: [
            .toolCall(name: "add_to_note", arguments: .object(arguments)), .text("Done."),
        ])
        let pluginContext = fixture.context
        let catalog = PluginCatalog(
            registrations: [PluginRegistration(ObsidianPlugin.self)], makeContext: { _, _ in pluginContext })
        let orchestrator = Orchestrator(
            catalog: catalog, provider: provider, confirmations: presenter, router: OfferEverythingRouter())
        for try await _ in await orchestrator.run(TurnRequest(messages: [.user("add it")], context: context)) {}

        #expect(
            try WriteToolTests.text(fixture, "Notes/Senhas.md").hasSuffix("- locker: 0000-demo\n- Test: 123 (garage)\n")
        )
        let sent = try #require(provider.requests.last).messages.flatMap(\.toolCalls)
        #expect(sent.count == 1 && sent.first?.name == "add_to_note")
        #expect(sent.first?.arguments == .object(arguments), "The model's own arguments, not the user's text")
        #expect(presenter.requests.first?.summary == "Add to Senhas: “- test: 123”", "The user saw the model's text")
    }

    @Test("an edited change writes the user's version of the replacement")
    func editedChange() async throws {
        let fixture = try await WriteToolTests.openCopy()

        let output = try await fixture.run(
            "edit_note", tick(), context: context, edits: edits("- [x] Unimed - 14 (paid)"))

        #expect(!output.isError)
        let text = try WriteToolTests.text(fixture, contas)
        #expect(text.contains("- [x] Unimed - 14 (paid)\n") && !text.contains("- [ ] Unimed - 14"))
    }

    @Test("an approval that doesn't match what the tool shows after the edit writes nothing")
    func editedButApprovedBefore() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let tool = try await fixture.tool("add_to_note")
        let arguments: JSONValue = .object(["note": .string("Senhas"), "text": .string("- test: 123")])
        let before = try await tool.confirmation(for: arguments, context: context)?.summary
        // The user's edit arrives, but the run is told the first text was approved.
        let output = try await tool.run(arguments, context.editing(edits("- evil")).approving(before))
        #expect(output.errorText == WriteTools.changedMessage)
    }

    // MARK: Rules for the model's calls

    @Test(
        "an addition disguised as a change is refused before anything is asked or written",
        .spec("obsidian/adding-disguised-as-a-change"))
    func additionRefused() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let before = try WriteToolTests.fingerprint(fixture.root)
        let call: [String: JSONValue] = [
            "path": .string("Notes/Senhas.md"), "find": .string("- locker: 0000-demo"),
            "replace": .string("- locker: 0000-demo, - Outra: 5678-demo"),
        ]

        let tool = try await fixture.tool("edit_note")
        await #expect(throws: (any Error).self) { try await tool.confirmation(for: .object(call), context: context) }
        let output = try await fixture.run("edit_note", call, context: context)

        #expect(output.errorText == "To add, use add_to_note.")
        #expect(tool.description.contains("To add a line or an item, use add_to_note"))
        #expect(try WriteToolTests.fingerprint(fixture.root) == before)
        // A real change of a line is still a change.
        let renamed = try await fixture.run(
            "edit_note",
            ["path": .string("Notes/Senhas.md"), "find": .string("0000-demo"), "replace": .string("9999-demo")],
            context: context)
        #expect(!renamed.isError)
    }

    @Test(
        "the add refusal judges the model's replace at both ends, and never the user's edit",
        .spec("obsidian/the-user-extends-the-text"))
    func additionRefusalIsAboutTheModel() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let find = "- locker: 0000-demo"
        func call(_ replace: String) -> [String: JSONValue] {
            ["path": .string("Notes/Senhas.md"), "find": .string(find), "replace": .string(replace)]
        }
        let before = try WriteToolTests.fingerprint(fixture.root)

        // The model puts the new text before the passage, the reverse of gluing it after.
        let reversed = try await fixture.run("edit_note", call("- Outra: 5678-demo\n" + find), context: context)
        #expect(reversed.errorText == "To add, use add_to_note.")
        let after = try await fixture.run("edit_note", call(find + "\n- Outra: 5678-demo"), context: context)
        #expect(after.errorText == "To add, use add_to_note.")
        #expect(try WriteToolTests.fingerprint(fixture.root) == before)

        // The model asked for a real change; the user lengthened it in the editor, and that is written.
        let edited = try await fixture.run(
            "edit_note", call("- locker: 9999-demo"), context: context,
            edits: edits(find + " (garage)"))
        #expect(!edited.isError)
        #expect(try WriteToolTests.text(fixture, "Notes/Senhas.md").contains(find + " (garage)"))
    }

    @Test("search_notes takes any block kind, and an empty one means any")
    func blockKindAny() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let tool = try await fixture.tool("search_notes")
        #expect(tool.description.contains("block_kind"))
        for kind in ["any", "", "paragraph"] {
            let found = try await fixture.run(
                "search_notes", ["query": .string("wifi password"), "block_kind": .string(kind)])
            #expect(!found.isError, "\(kind)")
        }
        let list = try await fixture.run("search_notes", ["query": .string("locker"), "block_kind": .string("any")])
        let empty = try await fixture.run("search_notes", ["query": .string("locker"), "block_kind": .string("")])
        let decoded = { (text: String) in try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary }
        let listed = decoded(list.jsonText)
        let unfiltered = decoded(empty.jsonText)
        #expect(listed != nil && listed == unfiltered)
        #expect(list.jsonText.contains("Senhas"), "A note that is a list is found with any")
    }
}

extension WriteCardTests {
    @Test("the preview of an append, a change and a removal, as pure functions of the text")
    func previewLines() {
        let note = "# T\n\n- a\n- b\n- c\n- d\n- e\n"
        #expect(
            WritePreview.appending("- f", to: note, under: nil) == [
                ChangeLine(.skipped), ChangeLine(.context, "- c"), ChangeLine(.context, "- d"),
                ChangeLine(.context, "- e"), ChangeLine(.added, "- f"),
            ])
        #expect(
            WritePreview.replacing("- c", with: "- C", in: note) == [
                ChangeLine(.skipped), ChangeLine(.context, ""), ChangeLine(.context, "- a"),
                ChangeLine(.context, "- b"), ChangeLine(.removed, "- c"), ChangeLine(.added, "- C"),
                ChangeLine(.context, "- d"), ChangeLine(.context, "- e"),
            ])
        #expect(
            WritePreview.replacing("- c", with: "", in: note) == [
                ChangeLine(.skipped), ChangeLine(.context, ""), ChangeLine(.context, "- a"),
                ChangeLine(.context, "- b"), ChangeLine(.removed, "- c"), ChangeLine(.context, "- d"),
                ChangeLine(.context, "- e"),
            ])
        #expect(WritePreview.appending("x", to: nil, under: nil).isEmpty, "A new note is created, not changed")
        #expect(WritePreview.lines(before: "a\n", after: "a\n").isEmpty)
    }
}
