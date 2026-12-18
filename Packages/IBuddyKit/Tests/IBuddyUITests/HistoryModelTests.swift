import Foundation
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyUI

@Suite("HistoryModel")
@MainActor
struct HistoryModelTests {
    private func model() throws -> (HistoryModel, PersistenceStack) {
        let stack = try PersistenceStack(storeURL: nil)
        return (HistoryModel(store: stack.conversations), stack)
    }

    @Test("it lists the conversations of the General project")
    func listsConversations() async throws {
        let (model, stack) = try model()
        _ = try await stack.conversations.createConversation(title: "Groceries")

        await model.load()

        #expect(model.conversations.map(\.title) == ["Groceries"])
    }

    @Test("renaming changes the title the list shows")
    func renames() async throws {
        let (model, stack) = try model()
        let conversation = try await stack.conversations.createConversation(title: "Old")
        await model.load()

        await model.rename(conversation.id, to: "  Groceries ")

        #expect(model.conversations.map(\.title) == ["Groceries"])
        #expect(try await stack.conversations.conversation(conversation.id)?.title == "Groceries")
    }

    @Test("a blank title is ignored")
    func blankTitleIsIgnored() async throws {
        let (model, stack) = try model()
        let conversation = try await stack.conversations.createConversation(title: "Keep")
        await model.load()

        await model.rename(conversation.id, to: "   ")

        #expect(model.conversations.map(\.title) == ["Keep"])
    }

    @Test("deleting removes the conversation")
    func deletes() async throws {
        let (model, stack) = try model()
        let conversation = try await stack.conversations.createConversation(title: "Gone")
        await model.load()

        await model.delete(conversation.id)

        #expect(model.conversations.isEmpty)
        #expect(try await stack.conversations.conversation(conversation.id) == nil)
    }

    @Test("a new conversation is added to the list")
    func creates() async throws {
        let (model, _) = try model()

        let created = await model.create()

        #expect(created != nil)
        #expect(model.conversations.count == 1)
    }
}
