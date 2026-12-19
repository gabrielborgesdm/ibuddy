import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyTestSupport
import SwiftData
import Testing

@testable import IBuddyServices

@Suite("Persistence schema version 3")
struct SchemaVersionThreeTests {
    private func image(_ name: String = "a.jpg") -> PreparedAttachment {
        PreparedAttachment(
            filename: name, typeIdentifier: "public.jpeg", kind: .image, data: Data("px".utf8), fileExtension: "jpg")
    }

    private func attachmentsDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "att-\(UUID().uuidString)")
    }

    @Test("a version 2 store with stops and tool cards opens under version 3 with nothing lost")
    func versionTwoStoreOpensUnderVersionThree() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "v2-\(UUID().uuidString)/IBuddy.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let conversationID = UUID()
        let card = IBuddyPluginSDK.Attachment(kind: "reminders.list", title: "Reminders", summary: "2", payload: .null)
        do {
            let schema = Schema(versionedSchema: IBuddySchemaV2.self)
            let container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            let project = IBuddySchemaV2.ProjectRecord(id: Project.generalID, name: "General", createdAt: Date())
            context.insert(project)
            let conversation = IBuddySchemaV2.ConversationRecord(
                id: conversationID, project: project, title: "Old chat", createdAt: Date())
            conversation.staysOnDevice = true
            context.insert(conversation)
            let messages = ["Remind me", "Here", "Stopped"].enumerated().map { index, text in
                IBuddySchemaV2.MessageRecord(
                    id: UUID(), conversation: conversation, sequence: index + 1,
                    role: index == 0 ? "user" : "assistant",
                    content: text, status: "complete", providerID: "apple.foundation-model", createdAt: Date(),
                    toolCallID: nil, toolID: nil, toolName: nil, toolArguments: nil, toolIsError: false,
                    cloudAllowed: true, restrictedBy: nil, containsUntrusted: false)
            }
            messages.forEach(context.insert)
            messages[2].stopReason = "network"
            messages[2].stopOfferedProviderID = "openai.chatgpt"
            let child = IBuddySchemaV2.AttachmentRecord(
                id: UUID(), message: messages[1], order: 0, kind: card.kind, payload: try JSONEncoder().encode(card))
            context.insert(child)
            try context.save()
        }

        let stack = try PersistenceStack(storeURL: url)

        let conversation = try #require(try await stack.conversations.conversation(conversationID))
        #expect(conversation.title == "Old chat" && conversation.staysOnDevice)
        #expect(conversation.model == nil, "A conversation from before has no saved model yet")
        let messages = try await stack.conversations.messages(in: conversationID)
        #expect(messages.map(\.content) == ["Remind me", "Here", "Stopped"])
        #expect(messages[1].attachments == [card], "Tool cards survive")
        #expect(messages[2].stop?.reason == "network" && messages[2].stop?.offeredProviderID == "openai.chatgpt")
        #expect(messages.allSatisfy { $0.inputAttachments.isEmpty && $0.modelID == nil })
    }

    @Test("a conversation saves its model, and saving the default never replaces a pick")
    func modelChoice() async throws {
        let store = try PersistenceStack(storeURL: nil).conversations
        let conversation = try await store.createConversation()
        #expect(conversation.model == nil)

        let pick = ModelChoice(providerID: "openai.chatgpt", modelID: "gpt-5", displayName: "GPT-5")
        #expect(try await store.saveModelIfMissing(pick, for: conversation.id))
        let other = ModelChoice(providerID: "apple.foundation-model")
        #expect(try await store.saveModelIfMissing(other, for: conversation.id) == false)
        #expect(try await store.conversation(conversation.id)?.model == pick)

        try await store.setModel(other, for: conversation.id)
        #expect(try await store.conversation(conversation.id)?.model == other)
    }

    @Test("the one-time pass saves the default only in conversations that have messages and no model")
    func oneTimePass() async throws {
        let store = try PersistenceStack(storeURL: nil).conversations
        let old = try await store.createConversation()
        _ = try await store.append(NewMessage(role: .user, content: "hi"), to: old.id)
        let empty = try await store.createConversation()
        let picked = try await store.createConversation()
        _ = try await store.append(NewMessage(role: .user, content: "hi"), to: picked.id)
        try await store.setModel(ModelChoice(providerID: "openai.chatgpt", modelID: "gpt-5"), for: picked.id)

        let changed = try await store.saveModelInConversationsWithoutOne(
            ModelChoice(providerID: "apple.foundation-model"))

        #expect(changed == 1)
        #expect(try await store.conversation(old.id)?.model?.providerID == "apple.foundation-model")
        #expect(try await store.conversation(empty.id)?.model == nil)
        #expect(try await store.conversation(picked.id)?.model?.modelID == "gpt-5")
    }

    @Test("a message saves its attachments and the model that wrote an answer, and they survive a relaunch")
    func attachmentsAndAnswerModelRoundTrip() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "rt-\(UUID().uuidString)/IBuddy.store")
        let directory = attachmentsDirectory()
        defer {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: directory)
        }
        let files = FileAttachmentStore(directory: directory)
        var stack: PersistenceStack? = try PersistenceStack(storeURL: url, attachments: files)
        let store = try #require(stack?.conversations)
        let conversation = try await store.createConversation()
        let photo = try await files.save(image(), in: conversation.id)
        let pdf = try await files.save(
            PreparedAttachment(
                filename: "lease.pdf", typeIdentifier: "com.adobe.pdf", kind: .document, data: Data("p".utf8),
                fileExtension: "pdf", extractedText: "text", extraction: ExtractionSummary(characters: 4)),
            in: conversation.id)
        _ = try await store.append(
            NewMessage(role: .user, content: "look", inputAttachments: [photo, pdf]), to: conversation.id)
        let answer = try await store.append(NewMessage(role: .assistant, content: "ok"), to: conversation.id)
        try await store.update(answer.id, with: MessageUpdate(modelID: "gpt-5", modelDisplayName: "GPT-5"))
        stack = nil

        let reopened = try PersistenceStack(storeURL: url, attachments: files)
        let messages = try await reopened.conversations.messages(in: conversation.id)
        #expect(messages[0].inputAttachments == [photo, pdf])
        #expect(messages[1].modelID == "gpt-5" && messages[1].modelDisplayName == "GPT-5")
        #expect(try await files.extractedText(for: pdf) == "text")
    }

    @Test("delete and deleteIfEmpty remove a conversation's attachment files")
    func deleteRemovesFiles() async throws {
        let directory = attachmentsDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = FileAttachmentStore(directory: directory)
        let store = try PersistenceStack(storeURL: nil, attachments: files).conversations

        let sent = try await store.createConversation()
        let photo = try await files.save(image(), in: sent.id)
        _ = try await store.append(NewMessage(role: .user, content: "x", inputAttachments: [photo]), to: sent.id)
        let draftOnly = try await store.createConversation()
        _ = try await files.save(image("draft.jpg"), in: draftOnly.id)

        try await store.deleteIfEmpty(draftOnly.id)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: draftOnly.id.uuidString).path))
        try await store.deleteIfEmpty(sent.id)
        #expect(try await files.data(for: photo) == Data("px".utf8), "A conversation with messages is kept")
        try await store.delete(sent.id)
        await #expect(throws: AttachmentStoreError.missing) { try await files.data(for: photo) }
    }

    @Test(.spec("chat-attachments/deleting-a-conversation-deletes-its-files"))
    func deletingAConversationDeletesItsFiles() async throws {
        let directory = attachmentsDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = FileAttachmentStore(directory: directory)
        let store = try PersistenceStack(storeURL: nil, attachments: files).conversations
        let conversation = try await store.createConversation()
        let photo = try await files.save(image(), in: conversation.id)
        let pdf = try await files.save(
            PreparedAttachment(
                filename: "lease.pdf", typeIdentifier: "com.adobe.pdf", kind: .document, data: Data("p".utf8),
                fileExtension: "pdf", extractedText: "Rent is due.", extraction: ExtractionSummary(characters: 12)),
            in: conversation.id)
        _ = try await store.append(
            NewMessage(role: .user, content: "look", inputAttachments: [photo, pdf]), to: conversation.id)
        let paths =
            [photo, pdf].flatMap { [files.fileURL(for: $0).path] }
            + [pdf.extractedTextPath].compactMap {
                $0.map { directory.appending(path: $0).path }
            }
        #expect(paths.allSatisfy { FileManager.default.fileExists(atPath: $0) })

        try await store.delete(conversation.id)

        #expect(paths.allSatisfy { !FileManager.default.fileExists(atPath: $0) }, "No copy of either file is kept")
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: conversation.id.uuidString).path))
    }

    @Test(.spec("chat-attachments/draft-left-behind-when-the-app-quits"))
    func draftLeftBehindWhenTheAppQuits() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "quit-\(UUID().uuidString)/IBuddy.store")
        let directory = attachmentsDirectory()
        defer {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: directory)
        }
        let files = FileAttachmentStore(directory: directory)
        var stack: PersistenceStack? = try PersistenceStack(storeURL: url, attachments: files)
        let store = try #require(stack?.conversations)
        let conversation = try await store.createConversation()
        let sent = try await files.save(image("sent.jpg"), in: conversation.id)
        _ = try await store.append(NewMessage(role: .user, content: "x", inputAttachments: [sent]), to: conversation.id)
        // A photo attached to the draft, then the app is force-quit: nothing removes it.
        let draft = try await files.save(image("draft.jpg"), in: conversation.id)
        stack = nil

        // The next launch opens the store and sweeps before anything else.
        let relaunched = try PersistenceStack(storeURL: url, attachments: files)
        try await relaunched.sweepAttachments()

        await #expect(throws: AttachmentStoreError.missing, "No copy of the draft photo is kept") {
            try await files.data(for: draft)
        }
        #expect(try await files.data(for: sent) == Data("px".utf8), "The sent attachments are still there")
        #expect(try await relaunched.conversations.messages(in: conversation.id).first?.inputAttachments == [sent])
    }

    @Test("attachment references list what each conversation's messages carry, and the sweep uses them")
    func sweepUsesReferences() async throws {
        let directory = attachmentsDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = FileAttachmentStore(directory: directory)
        let stack = try PersistenceStack(storeURL: nil, attachments: files)
        let conversation = try await stack.conversations.createConversation()
        let sent = try await files.save(image("sent.jpg"), in: conversation.id)
        let draft = try await files.save(image("draft.jpg"), in: conversation.id)
        _ = try await stack.conversations.append(
            NewMessage(role: .user, content: "x", inputAttachments: [sent]), to: conversation.id)

        #expect(try await stack.conversations.attachmentReferences()[conversation.id] == [sent.id])
        try await stack.sweepAttachments()

        #expect(try await files.data(for: sent) == Data("px".utf8))
        await #expect(throws: AttachmentStoreError.missing) { try await files.data(for: draft) }
    }

    @Test("the sweep deletes nothing when a message's attachments can't be read")
    func sweepKeepsFilesWhenReferencesCantBeRead() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "bad-\(UUID().uuidString)/IBuddy.store")
        let directory = attachmentsDirectory()
        defer {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: directory)
        }
        let files = FileAttachmentStore(directory: directory)
        var stack: PersistenceStack? = try PersistenceStack(storeURL: url, attachments: files)
        let store = try #require(stack?.conversations)
        let conversation = try await store.createConversation()
        let sent = try await files.save(image("sent.jpg"), in: conversation.id)
        _ = try await store.append(NewMessage(role: .user, content: "x", inputAttachments: [sent]), to: conversation.id)
        stack = nil
        // The saved list of attachments is damaged.
        do {
            let schema = Schema(versionedSchema: IBuddySchemaV3.self)
            let container = try ModelContainer(
                for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            for record in try context.fetch(FetchDescriptor<MessageRecord>()) {
                record.inputAttachments = Data("not json".utf8)
            }
            try context.save()
        }

        let relaunched = try PersistenceStack(storeURL: url, attachments: files)
        await #expect(throws: (any Error).self) { try await relaunched.sweepAttachments() }

        #expect(try await files.data(for: sent) == Data("px".utf8), "The file the message needs is kept")
    }
}
