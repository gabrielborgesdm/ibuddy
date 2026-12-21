import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("Attachment store")
struct AttachmentStoreTests {
    private func makeStore() -> (store: FileAttachmentStore, directory: URL) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "attachments-\(UUID().uuidString)")
        return (FileAttachmentStore(directory: directory), directory)
    }

    private func image(_ name: String = "a.jpg", bytes: String = "pixels") -> PreparedAttachment {
        PreparedAttachment(
            filename: name, typeIdentifier: "public.jpeg", kind: .image, data: Data(bytes.utf8), fileExtension: "jpg")
    }

    private func document(text: String = "hello") -> PreparedAttachment {
        PreparedAttachment(
            filename: "lease.pdf", typeIdentifier: "com.adobe.pdf", kind: .document, data: Data("pdf".utf8),
            fileExtension: "pdf", extractedText: text, extraction: ExtractionSummary(characters: text.count))
    }

    @Test(
        .spec("security/attachment-copies-are-protected-while-locked"),
        .disabled(if: isSimulator, "The Simulator reports no file protection class; this runs on the Mac"),
        .disabled(if: isCI, "The CI virtual machine reports no file protection class; this runs on a real Mac"))
    func copiesAreProtected() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let saved = try await store.save(document(), in: UUID())

        for path in [saved.storagePath, saved.extractedTextPath ?? ""] {
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.appending(path: path).path)
            #expect(
                attributes[.protectionKey] as? FileProtectionType == .complete,
                "\(path) can't be read while the device is locked")
        }
    }

    @Test("a saved attachment reads back, with its text, and paths stay relative")
    func readsBack() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let conversation = UUID()
        let saved = try await store.save(document(text: "page one"), in: conversation)

        #expect(try await store.data(for: saved) == Data("pdf".utf8))
        #expect(try await store.extractedText(for: saved) == "page one")
        #expect(saved.storagePath.hasPrefix(conversation.uuidString + "/") && !saved.storagePath.hasPrefix("/"))
        #expect(saved.byteCount == 3 && saved.kind == .document)
    }

    @Test("a copy that is gone reads as missing")
    func missingCopy() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let saved = try await store.save(image(), in: UUID())
        try FileManager.default.removeItem(at: store.fileURL(for: saved))

        await #expect(throws: AttachmentStoreError.missing) { try await store.data(for: saved) }
        await #expect(throws: AttachmentStoreError.missing) { try await store.extractedText(for: saved) }
    }

    @Test("a stored path that climbs out of the directory is treated as missing")
    func traversalIsMissing() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let escape = InputAttachment(
            filename: "x", typeIdentifier: "public.png", kind: .image, storagePath: "../outside.png", byteCount: 1)
        await #expect(throws: AttachmentStoreError.missing) { try await store.data(for: escape) }
    }

    @Test("remove deletes one attachment's files and keeps the others")
    func removeOne() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let conversation = UUID()
        let first = try await store.save(document(), in: conversation)
        let second = try await store.save(image(), in: conversation)

        try await store.remove(first)

        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: first).path))
        #expect(try await store.data(for: second) == Data("pixels".utf8))
        try await store.remove(first)  // removing twice is harmless
    }

    @Test("removeAll deletes a conversation's folder and no other")
    func removeAll() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gone = UUID()
        let kept = UUID()
        let goneFile = try await store.save(image(), in: gone)
        let keptFile = try await store.save(image(), in: kept)

        try await store.removeAll(conversationID: gone)

        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: gone.uuidString).path))
        #expect(try await store.data(for: keptFile) == Data("pixels".utf8))
        await #expect(throws: AttachmentStoreError.missing) { try await store.data(for: goneFile) }
    }

    @Test("the launch sweep keeps referenced files and deletes unreferenced ones")
    func sweep() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let conversation = UUID()
        let orphanConversation = UUID()
        let sent = try await store.save(document(), in: conversation)
        let draft = try await store.save(image(), in: conversation)
        let orphan = try await store.save(image(), in: orphanConversation)

        try await store.sweep(keeping: [conversation: [sent.id]])

        #expect(try await store.data(for: sent) == Data("pdf".utf8), "A sent attachment is kept")
        #expect(try await store.extractedText(for: sent) == "hello", "...with its text")
        await #expect(throws: AttachmentStoreError.missing) { try await store.data(for: draft) }
        await #expect(throws: AttachmentStoreError.missing) { try await store.data(for: orphan) }
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: orphanConversation.uuidString).path))
    }

    @Test("sweeping before anything was stored does nothing")
    func sweepWithNoDirectory() async throws {
        let (store, _) = makeStore()
        try await store.sweep(keeping: [:])
    }
}
