import Foundation
import IBuddyCore
import SwiftData
import Testing

@testable import IBuddyServices

@Suite("Persistence schema version 5")
struct SchemaVersionFiveTests {
    private func storeURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)/IBuddy.store")
    }

    @Test("a version 4 store opens under version 5 with nothing lost, and its messages have no tool limit")
    func versionFourStoreOpensUnderVersionFive() async throws {
        let url = storeURL("v4")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let conversationID = UUID()
        do {
            let schema = Schema(versionedSchema: IBuddySchemaV4.self)
            let container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            let project = IBuddySchemaV4.ProjectRecord(id: Project.generalID, name: "General", createdAt: Date())
            context.insert(project)
            let conversation = IBuddySchemaV4.ConversationRecord(
                id: conversationID, project: project, title: "Old chat", createdAt: Date())
            context.insert(conversation)
            context.insert(
                IBuddySchemaV4.MessageRecord(
                    id: UUID(), conversation: conversation, sequence: 1, role: "user", content: "What's on today?",
                    status: "complete", providerID: nil, createdAt: Date(), toolCallID: nil, toolID: nil,
                    toolName: nil, toolArguments: nil, toolIsError: false, cloudAllowed: true, restrictedBy: nil,
                    containsUntrusted: false))
            try context.save()
        }

        let stack = try PersistenceStack(storeURL: url)

        let messages = try await stack.conversations.messages(in: conversationID)
        #expect(messages.map(\.content) == ["What's on today?"])
        #expect(messages.allSatisfy { $0.allowedTools == nil })
    }

    @Test("a user message saves the tools its turn was limited to, and they survive a relaunch")
    func allowedToolsRoundTrip() async throws {
        let url = storeURL("limit")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var stack: PersistenceStack? = try PersistenceStack(storeURL: url)
        let store = try #require(stack?.conversations)
        let conversation = try await store.createConversation()
        _ = try await store.append(
            NewMessage(role: .user, content: "Dentist", allowedTools: ["ibuddy.calendar.add_event"]),
            to: conversation.id)
        _ = try await store.append(NewMessage(role: .user, content: "Free"), to: conversation.id)
        stack = nil

        let reopened = try PersistenceStack(storeURL: url)
        let saved = try await reopened.conversations.messages(in: conversation.id)
        #expect(saved.map(\.allowedTools) == [["ibuddy.calendar.add_event"], nil])
    }
}
