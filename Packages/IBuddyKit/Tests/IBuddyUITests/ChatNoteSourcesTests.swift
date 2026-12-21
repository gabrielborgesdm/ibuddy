import Foundation
import IBuddyCore
import IBuddyDesignSystem
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent
@testable import IBuddyUI

/// What the chat holds as a turn's sources when the turn ends, and what a loaded conversation holds: the same.
@Suite("Chat: a turn's note sources, live and after a reload")
@MainActor
struct ChatNoteSourcesTests {
    private func note(_ id: String, _ path: String, title: String) -> NoteCitation {
        NoteCitation(
            id: id, kind: .note, title: title, pluginID: "ibuddy.obsidian", sourceID: "vault", documentID: path)
    }

    /// A tool result whose card opens the note `id`.
    private func card(opening id: String) -> ToolRun {
        let attachment = IBuddyPluginSDK.Attachment(
            kind: "obsidian.checklist", title: "Bills", payload: .object(["link": .string("ibuddy-source://\(id)")]))
        return ToolRun(
            call: ToolCall(id: "c1", name: "read_note", arguments: .object([:])),
            toolID: ToolID(pluginID: "ibuddy.obsidian", toolName: "read_note"),
            result: ToolResultPayload(callID: "c1", name: "read_note", content: "ok"), attachments: [attachment],
            actions: [], policy: .initial)
    }

    private func events() -> [TurnEvent] {
        [
            .noteCitation(note("n1", "Trips/Lisbon trip.md", title: "Lisbon trip")),
            .noteCitation(note("n2", "Finance/Bills.md", title: "Bills")),
            .noteCitation(note("n3", "Notes/Unused.md", title: "Unused")),
            .toolFinished(card(opening: "n2")),
            .text("You fly back on 14 March ([Lisbon trip](ibuddy-source://n1))."), .finished(.completed),
        ]
    }

    private func listed(_ model: ChatModel) -> [String] {
        (model.items.last { $0.assistantText != nil }.flatMap { model.answers[$0.id] }?.sources ?? []).compactMap(
            \.sourceID)
    }

    private func kept(_ model: ChatModel) -> [String] {
        model.items.flatMap(\.noteSources).map(\.id)
    }

    @Test(
        "when a turn ends the chat holds the notes its answer links to and its cards open, as a reloaded one does",
        .spec("chat/sources-are-the-same-after-a-reload"))
    func liveEqualsSaved() async throws {
        // Live.
        let runner = PreviewTurnRunner()
        let live = ChatModel(
            conversationID: UUID(), runner: runner, clipboard: RecordingClipboard(), announce: { _ in })
        live.draft = "When do I fly back, and what do I owe?"
        live.send()
        for event in events() { runner.emit(event) }
        runner.finish()
        _ = await eventually { !live.isStreaming }

        // Saved, then loaded again.
        let stack = try PersistenceStack(storeURL: nil)
        let conversation = try await stack.conversations.createConversation()
        _ = try await stack.conversations.append(NewMessage(role: .user, content: "When?"), to: conversation.id)
        var recorder = TurnRecorder(store: stack.conversations, conversationID: conversation.id)
        for event in events() { try await recorder.record(event) }
        let stored = try await stack.conversations.messages(in: conversation.id)
        let reloaded = ChatModel(
            conversationID: conversation.id, runner: PreviewTurnRunner(), history: ChatItem.items(from: stored),
            clipboard: RecordingClipboard(), announce: { _ in })

        #expect(kept(live) == ["n1", "n2"], "The unused search hit is dropped: \(kept(live))")
        #expect(kept(reloaded) == kept(live))
        #expect(listed(live) == ["n1"], "Sources lists the note the answer links to, not the card's")
        #expect(listed(reloaded) == listed(live))
        for model in [live, reloaded] {
            let cardItem = try #require(model.items.first { if case .attachments = $0.content { true } else { false } })
            model.openSource("n2", from: cardItem.id)
            #expect(model.openedSource?.documentID == "Finance/Bills.md", "The card's Open works")
            model.closeOpenedSource()
            model.openSource("n3")
            #expect(model.openedSource == nil, "A note nothing linked or opened isn't there to open")
        }
    }

    @Test("an id is looked up in its own turn only", .spec("chat/an-id-opens-only-a-note-of-its-own-turn"))
    func scopedToTheTurn() async throws {
        let runner = PreviewTurnRunner()
        let model = ChatModel(
            conversationID: UUID(), runner: runner, clipboard: RecordingClipboard(), announce: { _ in })
        model.draft = "First"
        model.send()
        runner.emit(.noteCitation(note("a1", "A.md", title: "A")))
        runner.emit(.text("See [A](ibuddy-source://a1)."))
        runner.emit(.finished(.completed))
        runner.finish()
        _ = await eventually { !model.isStreaming }
        let first = try #require(model.items.last { $0.assistantText != nil })

        model.draft = "Second"
        model.send()
        runner.emit(.noteCitation(note("b1", "B.md", title: "B")))
        runner.emit(.text("See [B](ibuddy-source://b1)."))
        runner.emit(.finished(.completed))
        runner.finish()
        _ = await eventually { !model.isStreaming }
        let second = try #require(model.items.last { $0.assistantText != nil })

        #expect(model.citation(for: "a1", from: first.id)?.documentID == "A.md")
        #expect(model.citation(for: "a1", from: second.id) == nil, "Another turn's id opens nothing here")
        #expect(model.citation(for: "b1", from: first.id) == nil)
        #expect(model.citation(for: "b1")?.documentID == "B.md", "Without an item, the latest turn")
    }

    @Test(
        "resuming a stopped turn keeps the notes it cited, so the answer's links still open",
        .spec("chat/notes-found-before-a-stop-can-still-be-cited-after-it"))
    func resumeKeepsCitations() async throws {
        let runner = PreviewTurnRunner()
        let model = ChatModel(
            conversationID: UUID(), runner: runner, clipboard: RecordingClipboard(), announce: { _ in })
        model.draft = "When do I fly?"
        model.send()
        runner.emit(.noteCitation(note("n1", "Trips/Lisbon trip.md", title: "Lisbon trip")))
        let stop = ProviderStop(providerID: "local", providerName: "On-device", reason: .declined)
        runner.emit(.finished(.providerStopped(stop, TurnCheckpoint(messages: []))))
        runner.finish()
        _ = await eventually { !model.isStreaming }
        let card = try #require(model.items.first { $0.isStop })

        model.retryStop(card.id)
        runner.emit(.text("On 14 March ([Lisbon trip](ibuddy-source://n1))."))
        runner.emit(.finished(.completed))
        runner.finish()
        _ = await eventually { !model.isStreaming }

        let answer = try #require(model.items.last { $0.assistantText != nil })
        #expect(model.answers[answer.id]?.sources.compactMap(\.sourceID) == ["n1"])
        #expect(model.citation(for: "n1", from: answer.id)?.documentID == "Trips/Lisbon trip.md")
    }

    @Test(
        "tapping a note's row opens its preview, and a page's row opens its address",
        .spec("design-system/note-row-in-sources"))
    func tappingARow() throws {
        let lisbon = note("n1", "Trips/Lisbon trip.md", title: "Lisbon trip")
        let row = SourceItem(sourceID: "n1", kind: .note, title: "Lisbon trip", location: "Return flight")
        let page = SourceItem(url: try #require(URL(string: "https://www.apple.com/newsroom")), title: "News")

        #expect(SourcesSheet.tap(on: row, citation: { $0 == "n1" ? lisbon : nil }) == .preview(lisbon))
        #expect(SourcesSheet.tap(on: row, citation: { _ in nil }) == .nothing, "A note the chat no longer holds")
        #expect(SourcesSheet.tap(on: row, citation: nil) == .nothing, "A sheet with no preview")
        #expect(SourcesSheet.tap(on: page, citation: { _ in lisbon }) == .address(page.url))
    }
}
