import Foundation
import IBuddyCore
import IBuddyTestSupport
import SwiftData
import Testing

@testable import IBuddyServices

@Suite("Persistence schema version 4")
struct SchemaVersionFourTests {
    private func storeURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)/IBuddy.store")
    }

    private func makeFolder(for url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    private func citation(_ address: String, _ title: String) throws -> WebCitation {
        let url = try #require(URL(string: address))
        return try #require(WebCitation(url: url, title: title))
    }

    @Test("a version 3 store opens under version 4 with nothing lost, and its messages have no sources")
    func versionThreeStoreOpensUnderVersionFour() async throws {
        let url = storeURL("v3")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try makeFolder(for: url)
        let conversationID = UUID()
        do {
            let schema = Schema(versionedSchema: IBuddySchemaV3.self)
            let container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            let project = IBuddySchemaV3.ProjectRecord(id: Project.generalID, name: "General", createdAt: Date())
            context.insert(project)
            let conversation = IBuddySchemaV3.ConversationRecord(
                id: conversationID, project: project, title: "Old chat", createdAt: Date())
            conversation.chosenProviderID = "openai.chatgpt"
            conversation.chosenModelID = "gpt-6-luna"
            context.insert(conversation)
            let messages = ["What's new in iOS?", "iOS 27.3 is out."].enumerated().map { index, text in
                IBuddySchemaV3.MessageRecord(
                    id: UUID(), conversation: conversation, sequence: index + 1,
                    role: index == 0 ? "user" : "assistant", content: text, status: "complete",
                    providerID: "openai.chatgpt", createdAt: Date(), toolCallID: nil, toolID: nil, toolName: nil,
                    toolArguments: nil, toolIsError: false, cloudAllowed: true, restrictedBy: nil,
                    containsUntrusted: index == 1)
            }
            messages.forEach(context.insert)
            messages[1].modelID = "gpt-6-luna"
            try context.save()
        }

        let stack = try PersistenceStack(storeURL: url)

        let conversation = try #require(try await stack.conversations.conversation(conversationID))
        #expect(conversation.title == "Old chat")
        #expect(conversation.model?.modelID == "gpt-6-luna")
        let messages = try await stack.conversations.messages(in: conversationID)
        #expect(messages.map(\.content) == ["What's new in iOS?", "iOS 27.3 is out."])
        #expect(messages.map(\.containsUntrusted) == [false, true])
        #expect(messages[1].modelID == "gpt-6-luna")
        #expect(messages.allSatisfy { $0.sources.isEmpty })
    }

    @Test("an answer saves its sources in order, and they survive a relaunch")
    func sourcesRoundTrip() async throws {
        let url = storeURL("sources")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var stack: PersistenceStack? = try PersistenceStack(storeURL: url)
        let store = try #require(stack?.conversations)
        let conversation = try await store.createConversation()
        let answer = try await store.append(NewMessage(role: .assistant, content: "iOS 27.3"), to: conversation.id)
        let sources = [
            try citation("https://www.apple.com/newsroom/ios-27-3/", "Apple Newsroom"),
            try citation("https://support.apple.com/en-us/122868", ""),
        ]
        try await store.update(answer.id, with: MessageUpdate(sources: sources))
        stack = nil

        let reopened = try PersistenceStack(storeURL: url)
        #expect(try await reopened.conversations.messages(in: conversation.id).first?.sources == sources)
    }

    @Test(.spec("security/non-web-link-is-never-offered"))
    func nonWebLinkIsNeverOffered() async throws {
        // A citation can't be made from a non-web URL, so none can be saved.
        for address in ["javascript:alert(1)", "ibuddy://settings", "ftp://files.example.com/a.txt", "https:"] {
            let url = try #require(URL(string: address))
            #expect(WebCitation(url: url, title: "x") == nil, "\(address)")
        }

        // A store written some other way, holding one, never gives it back.
        let url = storeURL("non-web")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try makeFolder(for: url)
        let conversationID = UUID()
        do {
            let schema = Schema(versionedSchema: IBuddySchemaV4.self)
            let container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            let project = IBuddySchemaV4.ProjectRecord(id: Project.generalID, name: "General", createdAt: Date())
            context.insert(project)
            let conversation = IBuddySchemaV4.ConversationRecord(
                id: conversationID, project: project, title: nil, createdAt: Date())
            context.insert(conversation)
            let message = IBuddySchemaV4.MessageRecord(
                id: UUID(), conversation: conversation, sequence: 1, role: "assistant", content: "Answer",
                status: "complete", providerID: "openai.chatgpt", createdAt: Date(), toolCallID: nil, toolID: nil,
                toolName: nil, toolArguments: nil, toolIsError: false, cloudAllowed: true, restrictedBy: nil,
                containsUntrusted: true)
            message.sources = Data(
                """
                [{"url":"javascript:alert(1)","title":"Click me"},
                 {"url":"https://www.apple.com/newsroom/","title":"Apple Newsroom"},
                 {"url":"ibuddy://settings","title":"Settings"},
                 {"title":"No address"}]
                """.utf8)
            context.insert(message)
            try context.save()
        }

        let messages = try await PersistenceStack(storeURL: url).conversations.messages(in: conversationID)

        #expect(messages.first?.sources.map(\.url.absoluteString) == ["https://www.apple.com/newsroom/"])
    }
}
