import Foundation
import IBuddyCore
import IBuddyPluginSDK
import Testing

@testable import IBuddyServices

/// A plugin reads a sent photo only from the conversation it was sent in.
@Suite("Conversation files")
struct StoredConversationFilesTests {
    private let here = UUID()
    private let elsewhere = UUID()
    private let photo = InputAttachment(
        filename: "IMG_1.jpg", typeIdentifier: "public.jpeg", kind: .image, storagePath: "a/IMG_1.jpg", byteCount: 3)

    private func files(
        read: @escaping @Sendable (InputAttachment, ConversationFileVersion) async throws -> Data
    ) -> StoredConversationFiles {
        let photo = photo
        let here = here
        return StoredConversationFiles(
            attachments: { conversation in conversation == here ? [photo] : [] }, data: read)
    }

    @Test("a file of the conversation is read with its name and type")
    func reads() async throws {
        let contents = try await files { _, _ in Data([1, 2, 3]) }.file(photo.id, in: here, version: .original)

        #expect(contents.name == "IMG_1.jpg" && contents.typeIdentifier == "public.jpeg")
        #expect(contents.data == Data([1, 2, 3]))
    }

    @Test("a file of another conversation is refused, and its bytes are never read")
    func otherConversation() async throws {
        let read = Counter()
        let reader = files { _, _ in
            await read.bump()
            return Data()
        }

        await #expect(throws: ConversationFileError.notInConversation) {
            try await reader.file(photo.id, in: elsewhere, version: .original)
        }
        await #expect(throws: ConversationFileError.notInConversation) {
            try await reader.file(UUID(), in: here, version: .original)
        }
        #expect(await read.reads == 0)
    }

    @Test("a file whose bytes are gone says so")
    func missing() async {
        await #expect(throws: ConversationFileError.missing) {
            try await files { _, _ in throw AttachmentStoreError.missing }.file(photo.id, in: here, version: .original)
        }
    }

    @Test("a file that can't be read now, such as while the iPhone is locked, is not reported as gone")
    func unavailable() async {
        // What a protected file throws before the first unlock, and any other read error.
        for failure in [CocoaError(.fileReadNoPermission), CocoaError(.fileReadUnknown)] {
            await #expect(throws: ConversationFileError.unavailable) {
                try await files { _, _ in throw failure }.file(photo.id, in: here, version: .original)
            }
        }
        #expect(ConversationFileError.unavailable.userMessageKey == "error.conversationFile.unavailable")
        #expect(ConversationFileError.notInConversation.userMessageKey != ConversationFileError.missing.userMessageKey)
    }

    @Test("the real stores give the original or the prepared copy, and refuse another conversation's file")
    func realStores() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "stored-files-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let attachments = FileAttachmentStore(directory: directory)
        let stack = try PersistenceStack(storeURL: nil, attachments: attachments)
        let mine = try await stack.conversations.createConversation().id
        let theirs = try await stack.conversations.createConversation().id
        func save(_ name: String, in conversation: UUID) async throws -> InputAttachment {
            let prepared = PreparedAttachment(
                filename: name, typeIdentifier: "public.heic", kind: .image, data: Data("PREPARED".utf8),
                fileExtension: "jpg", original: Data("ORIGINAL".utf8), originalHasLocation: true)
            let saved = try await attachments.save(prepared, in: conversation)
            _ = try await stack.conversations.append(
                NewMessage(role: .user, content: "photo", inputAttachments: [saved]), to: conversation)
            return saved
        }
        let own = try await save("IMG_1234.heic", in: mine)
        let foreign = try await save("IMG_9999.heic", in: theirs)
        let reader = StoredConversationFiles(store: stack.conversations, files: attachments)

        let original = try await reader.file(own.id, in: mine, version: .original)
        let prepared = try await reader.file(own.id, in: mine, version: .prepared)
        #expect(original.data == Data("ORIGINAL".utf8) && original.name == "IMG_1234.heic")
        #expect(prepared.data == Data("PREPARED".utf8))
        await #expect(throws: ConversationFileError.notInConversation) {
            try await reader.file(foreign.id, in: mine, version: .original)
        }
        await #expect(throws: ConversationFileError.notInConversation) {
            try await reader.file(own.id, in: theirs, version: .prepared)
        }
    }

    private actor Counter {
        private(set) var reads = 0
        func bump() { reads += 1 }
    }
}
