import Foundation
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginObsidian

/// The checklist card: what the tools put in it, and what a tap does to the note, on a temporary copy of the
/// fixture vault.
@Suite("Obsidian checklist card")
@MainActor
struct ChecklistTests {
    private static let bills = "Finance/Contas mensais.md"

    private func card(
        _ fixture: VaultFixture, path: String = Self.bills
    ) async throws -> IBuddyPluginSDK.Attachment {
        let output = try await fixture.run("read_note", ["path": .string(path), "block_kind": .string("task")])
        return try #require(
            output.attachments.first { $0.kind == "obsidian.checklist" }, "no checklist card: \(output.jsonText)")
    }

    private func model(_ fixture: VaultFixture, _ card: IBuddyPluginSDK.Attachment) -> ChecklistModel {
        ChecklistModel(payload: card.payload, registry: VaultRegistry(context: fixture.context))
    }

    private func task(_ model: ChecklistModel, _ text: String) throws -> ChecklistTask {
        try #require(model.content.sections.flatMap(\.tasks).first { $0.text == text }, "no task \(text)")
    }

    // MARK: What the tools return

    @Test(
        "read_note returns a checklist card, and says so, instead of a table",
        .spec("obsidian/showing-the-bills-checklist"))
    func readReturnsCard() async throws {
        let fixture = try await WriteToolTests.openCopy()

        let output = try await fixture.run("read_note", ["path": .string(Self.bills)])

        let card = try #require(output.attachments.first { $0.kind == "obsidian.checklist" })
        #expect(output.object["checklist_shown"]?.boolValue == true)
        #expect(card.payload["title"]?.stringValue == "Contas mensais")
        let lists = try #require(card.payload["lists"]?.arrayValue)
        #expect(lists.count == 2, "Two lists: this month's bills and last month's")
        #expect(lists[0]["heading"]?.stringValue == "Contas mensais")
        let first = try #require(lists[0]["tasks"]?.arrayValue)
        #expect(
            first.compactMap { $0["text"]?.stringValue } == [
                "Unimed - 14", "Aluguel - 5", "Internet - 20", "Energia - 25",
            ])
        #expect(first.compactMap { $0["done"]?.boolValue } == [false, true, false, false])
        #expect(card.payload["more"]?.numberValue == 0)
        // The chat's own note card has no task rows: the checklist card is where they are.
        #expect(output.attachments.allSatisfy { $0.kind != "obsidian.note" })
    }

    /// Regression for Try it round 2: a note read for its list only looked as if it had no picture, so the model
    /// said there was nothing to remove.
    @Test("read_note with block_kind says what else the part holds")
    func kindFilterSaysWhatItLeftOut() async throws {
        let fixture = try await WriteToolTests.openCopy()

        let filtered = try await fixture.run("read_note", ["path": .string(Self.bills), "block_kind": .string("task")])
        let leftOut = try #require(filtered.object["left_out"]?.objectValue, "no left_out: \(filtered.jsonText)")
        #expect(leftOut["heading"]?.numberValue == 2)
        #expect(leftOut["paragraph"]?.numberValue ?? 0 >= 1)
        #expect(leftOut["task"] == nil)
        #expect(filtered.object["left_out_hint"]?.stringValue?.contains("without block_kind") == true)
        #expect(filtered.object["hint"] == nil, "A read that isn't cut short has no read-the-rest hint")

        let whole = try await fixture.run("read_note", ["path": .string(Self.bills)])
        #expect(whole.object["left_out"] == nil)
    }

    @Test("a cut-short read with block_kind keeps both hints: the rest of the note, and the other kinds")
    func truncatedKindReadKeepsBothHints() async throws {
        let paragraphs = (1...60).map { "Paragraph \($0) of the long note, with enough words to take up some room." }
        let long =
            "# Long note\n\n## First\n\n" + paragraphs.joined(separator: "\n\n")
            + "\n\n## Table\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n## Last\n\n"
            + paragraphs.joined(separator: "\n\n") + "\n"
        let fixture = try await WriteToolTests.openCopy { root in
            try Data(long.utf8).write(to: root.appending(path: "Long note.md"))
        }

        let output = try await fixture.run(
            "read_note", ["path": .string("Long note.md"), "block_kind": .string("paragraph")])

        #expect(output.object["truncated"]?.boolValue == true, "The fixture must be longer than the read limit")
        #expect(output.object["left_out"]?.objectValue?["table"]?.numberValue == 1)
        #expect(output.object["left_out_hint"]?.stringValue?.contains("without block_kind") == true)
        #expect(output.object["hint"]?.stringValue?.contains("read the rest") == true)
        #expect(output.object["sections"]?.arrayValue?.isEmpty == false)
    }

    @Test("search_notes returns a checklist card for a task list it found")
    func searchReturnsCard() async throws {
        let fixture = try await WriteToolTests.openCopy()

        let output = try await fixture.run(
            "search_notes", ["query": .string("Unimed Aluguel Internet Energia"), "block_kind": .string("task")])

        #expect(output.attachments.contains { $0.kind == "obsidian.checklist" && $0.title == "Contas mensais" })
        #expect(output.object["checklist_shown"]?.boolValue == true)
    }

    @Test("a long list is cut at 30 tasks and the card points to the note")
    func caps() async throws {
        let fixture = try await WriteToolTests.openCopy { root in
            let text = "# Big\n\n" + (1...40).map { "- [ ] task \($0)" }.joined(separator: "\n") + "\n"
            try Data(text.utf8).write(to: root.appending(path: "Notes/Big.md"))
        }
        let card = try await card(fixture, path: "Notes/Big.md")
        #expect(card.payload["lists"]?.arrayValue?.first?["tasks"]?.arrayValue?.count == 30)
        #expect(card.payload["more"]?.numberValue == 10)
    }

    // MARK: Ticking

    @Test(
        "toggling flips only that line, and ticking it again flips it back",
        .spec("obsidian/ticking-a-task-from-the-card"))
    func toggleFlipsOnlyThatLine() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture)
        let model = model(fixture, card)
        await model.refresh()
        let before = try WriteToolTests.text(fixture, Self.bills)
        let others = try WriteToolTests.fingerprint(fixture.root).filter { $0.key != Self.bills }

        await model.toggle(try task(model, "Unimed - 14").id)

        let after = try WriteToolTests.text(fixture, Self.bills)
        #expect(after == before.replacingOccurrences(of: "- [ ] Unimed - 14", with: "- [x] Unimed - 14"))
        #expect(try task(model, "Unimed - 14").isDone && model.content.successCount == 1)
        #expect(try task(model, "Unimed - 14").state == .idle)
        #expect(try WriteToolTests.fingerprint(fixture.root).filter { $0.key != Self.bills } == others)
        await model.toggle(try task(model, "Unimed - 14").id)
        #expect(try WriteToolTests.text(fixture, Self.bills) == before)
    }

    @Test("two identical lines: the tapped one changes, the other doesn't")
    func duplicateLines() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture, path: "Notes/Duplicate lines.md")
        let model = model(fixture, card)
        await model.refresh()
        let second = try #require(model.content.sections.first?.tasks.last)
        #expect(second.text == "pay the plumber")

        await model.toggle(second.id)

        let text = try WriteToolTests.text(fixture, "Notes/Duplicate lines.md")
        #expect(text.contains("- [ ] pay the plumber\n- [ ] water the ferns\n- [x] pay the plumber"))
    }

    @Test("a note with Windows line endings keeps them")
    func keepsCRLF() async throws {
        let fixture = try await WriteToolTests.openCopy { root in
            try Data("# Bills\r\n\r\n- [ ] Rent\r\n- [ ] Gas\r\n".utf8).write(
                to: root.appending(path: "Notes/Bills.md"))
        }
        let card = try await card(fixture, path: "Notes/Bills.md")
        let model = model(fixture, card)
        await model.refresh()

        await model.toggle(try task(model, "Gas").id)

        #expect(try WriteToolTests.text(fixture, "Notes/Bills.md") == "# Bills\r\n\r\n- [ ] Rent\r\n- [x] Gas\r\n")
    }

    @Test(
        "a line changed in Obsidian after the card appeared writes nothing", .spec("obsidian/task-changed-in-obsidian"))
    func changedLine() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture)
        let model = model(fixture, card)
        await model.refresh()
        let edited = try WriteToolTests.text(fixture, Self.bills).replacingOccurrences(
            of: "Unimed - 14", with: "Unimed - 15")
        try Data(edited.utf8).write(to: fixture.root.appending(path: Self.bills))

        await model.toggle(try task(model, "Unimed - 14").id)

        #expect(try WriteToolTests.text(fixture, Self.bills) == edited)
        let row = try task(model, "Unimed - 14")
        #expect(!row.isDone && row.state == .message("The note changed in Obsidian"))
        #expect(model.content.failureCount == 1 && model.content.announcement?.text == "The note changed in Obsidian")
    }

    // MARK: Looking again

    @Test(
        "reopened: a task ticked in Obsidian shows done, and one that is gone says so and can't be tapped",
        .spec("obsidian/reopened-card"))
    func reopened() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture)
        var text = try WriteToolTests.text(fixture, Self.bills)
        text = text.replacingOccurrences(of: "- [ ] Unimed - 14", with: "- [x] Unimed - 14")
            .replacingOccurrences(of: "- [ ] Energia - 25\n", with: "")
        try Data(text.utf8).write(to: fixture.root.appending(path: Self.bills))

        let model = model(fixture, card)
        await model.refresh()

        #expect(try task(model, "Unimed - 14").isDone)
        #expect(try task(model, "Energia - 25").state == .missing("No longer in the note"))
        await model.toggle(try task(model, "Energia - 25").id)
        #expect(try WriteToolTests.text(fixture, Self.bills) == text, "A task that is gone can't be changed")
    }

    @Test("a disconnected vault makes the card read-only and nothing is written", .spec("obsidian/vault-disconnected"))
    func disconnected() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture)
        let before = try WriteToolTests.text(fixture, Self.bills)
        try await fixture.connector.disconnect(
            sourceID: try #require(await fixture.context.knowledge.sourceIDs().first))

        let model = model(fixture, card)
        await model.refresh()
        #expect(model.content.isReadOnly)
        #expect(model.content.readOnlyFooter == "Connect Personal in Sources to change this list")
        await model.toggle(try task(model, "Unimed - 14").id)

        #expect(try WriteToolTests.text(fixture, Self.bills) == before)
        #expect(try task(model, "Unimed - 14").state == .idle)
    }

    @Test("a note that is gone leaves the box as it was and says why")
    func cannotOpen() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture)
        let model = model(fixture, card)
        await model.refresh()
        let was = try task(model, "Unimed - 14").isDone
        try FileManager.default.removeItem(at: fixture.root.appending(path: Self.bills))

        await model.toggle(try task(model, "Unimed - 14").id)

        let row = try task(model, "Unimed - 14")
        #expect(row.isDone == was)
        guard case .message(let message) = row.state else {
            Issue.record("expected a message, got \(row.state)")
            return
        }
        #expect(message.hasPrefix("Couldn't change the note: "))
        #expect(model.content.failureCount == 1)
    }

    @Test(
        "a vault that can't be opened leaves the box as it was, says why, and announces it once",
        .spec("obsidian/write-that-fails"))
    func vaultCannotBeOpened() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let card = try await card(fixture)
        let model = model(fixture, card)
        await model.refresh()
        let was = try task(model, "Unimed - 14").isDone
        try FileManager.default.removeItem(at: fixture.root)

        await model.toggle(try task(model, "Unimed - 14").id)

        let row = try task(model, "Unimed - 14")
        #expect(row.isDone == was)
        #expect(row.state == .message("Couldn't change the note: Can't open Personal"))
        #expect(model.content.announcement?.text == "Couldn't change the note: Can't open Personal")
        #expect(
            model.content.announcement?.id == 1 && model.content.failureCount == 1,
            "Announced once, and the error haptic's trigger fired once")
    }
}
