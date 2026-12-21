import Foundation
import IBuddyCore
import IBuddyServices
import Testing

@testable import IBuddyAgent

/// Regression for Try it round 2: an answer that found nothing was saved with every note its searches returned.
@Suite("Saved note sources")
struct SavedNoteSourcesTests {
    private func note(_ id: String, _ path: String) -> NoteCitation {
        NoteCitation(id: id, kind: .note, title: id, pluginID: "ibuddy.obsidian", sourceID: "vault", documentID: path)
    }

    private func saved(after events: [TurnEvent]) async throws -> [NoteCitation] {
        let stack = try PersistenceStack(storeURL: nil)
        let conversation = try await stack.conversations.createConversation()
        _ = try await stack.conversations.append(NewMessage(role: .user, content: "Where?"), to: conversation.id)
        var recorder = TurnRecorder(store: stack.conversations, conversationID: conversation.id)
        for event in events { try await recorder.record(event) }
        let messages = try await stack.conversations.messages(in: conversation.id)
        return try #require(messages.last { $0.role == .assistant }).noteSources
    }

    @Test("an answer is saved with the notes it links to, not every note its tools returned")
    func savesLinkedOnly() async throws {
        let notes = try await saved(after: [
            .noteCitation(note("n1", "Notes/Plan.md")), .noteCitation(note("n2", "Notes/Ideas.md")),
            .text("It is in [Plan](ibuddy-source://n1)."), .finished(.completed),
        ])
        #expect(notes.map(\.id) == ["n1"])
    }

    @Test("an answer that links to nothing is saved with no note sources")
    func savesNoneWhenNothingIsLinked() async throws {
        let notes = try await saved(after: [
            .noteCitation(note("n1", "Notes/Plan.md")), .text("I couldn't find it."), .finished(.completed),
        ])
        #expect(notes.isEmpty)
    }
}
