import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyTestSupport
import SwiftData
import Testing

@testable import IBuddyServices

@Suite("Persistence")
struct PersistenceTests {
    private func temporaryStoreURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "store-\(UUID().uuidString)/IBuddy.store")
    }

    @Test(.spec("chat/general-project-exists-on-first-launch"))
    func generalProjectExistsOnFirstLaunch() async throws {
        let stack = try PersistenceStack(storeURL: nil)

        let projects = try await stack.projects.allProjects()

        let general = try #require(projects.first { $0.name == "General" })
        #expect(general.id == Project.generalID)
        #expect(general.conversationCount == 0)
        #expect(try await stack.conversations.conversations(in: general.id).isEmpty)
    }

    @Test("opening the same store again keeps one General project")
    func seedingIsIdempotent() async throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        _ = try PersistenceStack(storeURL: url)
        let second = try PersistenceStack(storeURL: url)
        #expect(try await second.projects.allProjects().filter { $0.name == "General" }.count == 1)
    }

    @Test(.spec("chat/conversation-survives-relaunch"))
    func conversationSurvivesRelaunch() async throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let first = try PersistenceStack(storeURL: url)
        let conversation = try await first.conversations.createConversation(title: "Groceries")
        _ = try await first.conversations.append(NewMessage(role: .user, content: "hello"), to: conversation.id)
        _ = try await first.conversations.append(
            NewMessage(role: .assistant, content: "hi there", providerID: "apple.foundation-model"),
            to: conversation.id)

        let relaunched = try PersistenceStack(storeURL: url)

        let conversations = try await relaunched.conversations.conversations()
        #expect(conversations.map(\.id) == [conversation.id])
        let messages = try await relaunched.conversations.messages(in: conversation.id)
        #expect(messages.map(\.content) == ["hello", "hi there"])
        #expect(messages.map(\.role) == [.user, .assistant])
        #expect(messages.map(\.sequence) == [1, 2])
    }

    @Test(.spec("chat/empty-new-conversation-is-not-kept"))
    func emptyNewConversationIsNotKept() async throws {
        let store = try PersistenceStack(storeURL: nil).conversations
        let empty = try await store.createConversation()
        let used = try await store.createConversation()
        _ = try await store.append(NewMessage(role: .user, content: "hello"), to: used.id)

        try await store.deleteIfEmpty(empty.id)
        try await store.deleteIfEmpty(used.id)

        #expect(try await store.conversations().map(\.id) == [used.id])
    }

    @Test(.spec("chat/deleting-a-conversation-removes-its-messages"))
    func deletingAConversationRemovesItsMessages() async throws {
        let stack = try PersistenceStack(storeURL: nil)
        let store = stack.conversations
        let doomed = try await store.createConversation()
        let kept = try await store.createConversation()
        for text in ["one", "two"] { _ = try await store.append(NewMessage(role: .user, content: text), to: doomed.id) }
        _ = try await store.append(NewMessage(role: .user, content: "keep"), to: kept.id)

        try await store.delete(doomed.id)

        #expect(try await store.conversation(doomed.id) == nil)
        #expect(try await store.messages(in: doomed.id).isEmpty)
        #expect(try await store.totalMessageCount() == 1)
        #expect(try await store.messages(in: kept.id).map(\.content) == ["keep"])
    }

    @Test(.spec("chat/rename-a-conversation"))
    func renameAConversation() async throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let stack = try PersistenceStack(storeURL: url)
        let conversation = try await stack.conversations.createConversation()

        try await stack.conversations.rename(conversation.id, to: "Groceries")

        #expect(try await stack.conversations.conversations().first?.title == "Groceries")
        let relaunched = try PersistenceStack(storeURL: url)
        #expect(try await relaunched.conversations.conversations().first?.title == "Groceries")
    }

    @Test("messages keep their policy, trust, tool and attachment fields")
    func messageFieldsRoundTrip() async throws {
        let stack = try PersistenceStack(storeURL: nil)
        let store = stack.conversations
        let conversation = try await store.createConversation()
        let card = IBuddyPluginSDK.Attachment(
            kind: "reminders.list", title: "Reminders", summary: "3 items", payload: .null)
        let saved = try await store.append(
            NewMessage(
                role: .tool, content: "result", status: .complete, toolCallID: "call-1",
                toolID: "ibuddy.reminders.list",
                toolName: "list_reminders", toolArguments: #"{"list":"Inbox"}"#, toolIsError: true,
                cloudAllowed: false, restrictedBy: "ibuddy.reminders", containsUntrusted: true, attachments: [card]),
            to: conversation.id)

        let loaded = try #require(try await store.messages(in: conversation.id).first)
        #expect(loaded == saved)
        #expect(loaded.toolID == "ibuddy.reminders.list" && loaded.toolName == "list_reminders")
        #expect(loaded.toolIsError && !loaded.cloudAllowed && loaded.containsUntrusted)
        #expect(loaded.restrictedBy == "ibuddy.reminders")
        #expect(loaded.attachments == [card])
    }

    @Test("updating a message changes only the fields given")
    func updateMessage() async throws {
        let stack = try PersistenceStack(storeURL: nil)
        let store = stack.conversations
        let conversation = try await store.createConversation()
        let message = try await store.append(
            NewMessage(role: .assistant, content: "par", status: .streaming), to: conversation.id)

        try await store.update(message.id, with: MessageUpdate(content: "partial", status: .stopped))

        let loaded = try #require(try await store.messages(in: conversation.id).first)
        #expect(loaded.content == "partial" && loaded.status == .stopped && loaded.cloudAllowed)
        let missing = UUID()
        await #expect(throws: StoreError.messageNotFound(missing)) {
            try await store.update(missing, with: MessageUpdate())
        }
    }

    @Test("conversations are listed most recently updated first, and adding a message moves one up")
    func orderingByUpdate() async throws {
        let stack = try PersistenceStack(storeURL: nil)
        let store = stack.conversations
        let older = try await store.createConversation(title: "older")
        let newer = try await store.createConversation(title: "newer")
        #expect(try await store.conversations().map(\.id) == [newer.id, older.id])
        _ = try await store.append(NewMessage(role: .user, content: "bump"), to: older.id)
        #expect(try await store.conversations().map(\.id) == [older.id, newer.id])
    }

    @Test("a conversation can't be created in a project that doesn't exist")
    func unknownProject() async throws {
        let stack = try PersistenceStack(storeURL: nil)
        let unknown = UUID()
        await #expect(throws: StoreError.projectNotFound(unknown)) {
            try await stack.conversations.createConversation(in: unknown)
        }
    }
}

@Suite("Persistence schema versions")
struct SchemaMigrationTests {
    @Test("a version 1 store opens under version 2 with nothing lost and every conversation unmarked")
    func versionOneStoreOpensUnderVersionTwo() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "migration-\(UUID().uuidString)/IBuddy.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let conversationID = UUID()
        do {
            let schema = Schema(versionedSchema: IBuddySchemaV1.self)
            let container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            let project = IBuddySchemaV1.ProjectRecord(id: Project.generalID, name: "General", createdAt: Date())
            context.insert(project)
            let conversation = IBuddySchemaV1.ConversationRecord(
                id: conversationID, project: project, title: "Old chat", createdAt: Date())
            context.insert(conversation)
            for (index, text) in ["Remind me", "Done"].enumerated() {
                context.insert(
                    IBuddySchemaV1.MessageRecord(
                        id: UUID(), conversation: conversation, sequence: index + 1,
                        role: index == 0 ? "user" : "assistant",
                        content: text, status: "complete", providerID: nil, createdAt: Date(), toolCallID: nil,
                        toolID: nil, toolName: nil, toolArguments: nil, toolIsError: false, cloudAllowed: true,
                        restrictedBy: nil, containsUntrusted: false))
            }
            try context.save()
        }

        let stack = try PersistenceStack(storeURL: url)

        let conversations = try await stack.conversations.conversations()
        #expect(conversations.map(\.id) == [conversationID])
        #expect(conversations.first?.title == "Old chat")
        #expect(conversations.allSatisfy { !$0.staysOnDevice }, "Every conversation starts unmarked")
        let messages = try await stack.conversations.messages(in: conversationID)
        #expect(messages.map(\.content) == ["Remind me", "Done"])
        #expect(messages.allSatisfy { $0.stop == nil })
    }

    @Test("a stop is saved on its message, replaced by a later one, retired by a new message, and survives a relaunch")
    func stopRoundTrip() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "stops-\(UUID().uuidString)/IBuddy.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var stack: PersistenceStack? = try PersistenceStack(storeURL: url)
        let store = try #require(stack?.conversations)
        let conversation = try await store.createConversation()
        let assistant = try await store.append(
            NewMessage(
                role: .assistant, content: "Partial", status: .needsHandoff,
                stop: StoredStop(reason: "network", offeredProviderID: "apple.foundation-model")),
            to: conversation.id)

        try await store.update(
            assistant.id, with: MessageUpdate(stop: StoredStop(reason: "rateLimited", offeredProviderID: nil)))
        try await store.retireStops(in: conversation.id)
        try await store.markStaysOnDevice(conversation.id)
        stack = nil

        let reopened = try PersistenceStack(storeURL: url)
        let message = try #require(try await reopened.conversations.messages(in: conversation.id).first)
        #expect(message.stop == StoredStop(reason: "rateLimited", offeredProviderID: nil, retired: true))
        #expect(try await reopened.conversations.conversation(conversation.id)?.staysOnDevice == true)
        try await reopened.conversations.update(message.id, with: MessageUpdate(clearStop: true))
        #expect(try await reopened.conversations.messages(in: conversation.id).first?.stop == nil)
    }
}
