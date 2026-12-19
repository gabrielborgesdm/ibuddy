import Foundation
import IBuddyCore
import IBuddyServices
import Synchronization

@testable import IBuddyAgent

/// Keeps attachments in memory, counts how often each is read, and can start failing reads, like a device
/// that has locked.
final class FakeAttachmentStore: AttachmentStore, Sendable {
    private struct State {
        var data: [String: Data] = [:]
        var text: [String: String] = [:]
        var reads: [UUID: Int] = [:]
        var locked = false
    }

    private let state = Mutex(State())

    /// Adds an image and describes it.
    func addImage(_ name: String = "Photo 1", bytes: String = "pixels") -> InputAttachment {
        let attachment = InputAttachment(
            filename: name, typeIdentifier: "public.jpeg", kind: .image, storagePath: "c/\(UUID().uuidString).jpg",
            byteCount: bytes.utf8.count)
        state.withLock { $0.data[attachment.storagePath] = Data(bytes.utf8) }
        return attachment
    }

    /// Adds a document with its extracted text and describes it.
    func addDocument(_ name: String = "notes.txt", text: String) -> InputAttachment {
        let attachment = InputAttachment(
            filename: name, typeIdentifier: "public.plain-text", kind: .document,
            storagePath: "c/\(UUID().uuidString).txt", byteCount: text.utf8.count,
            extractedTextPath: "c/\(UUID().uuidString).extracted.txt",
            extraction: ExtractionSummary(characters: text.count))
        state.withLock {
            $0.data[attachment.storagePath] = Data(text.utf8)
            $0.text[attachment.extractedTextPath ?? ""] = text
        }
        return attachment
    }

    /// Describes an attachment whose copy was never stored, or was deleted.
    func missingImage(_ name: String = "Gone") -> InputAttachment {
        InputAttachment(
            filename: name, typeIdentifier: "public.jpeg", kind: .image, storagePath: "c/missing.jpg", byteCount: 1)
    }

    /// From now on every read fails, as it does while the device is locked.
    func lock() { state.withLock { $0.locked = true } }

    /// How many times `attachment` was opened.
    func reads(of attachment: InputAttachment) -> Int { state.withLock { $0.reads[attachment.id] ?? 0 } }

    /// How many reads happened in all.
    var totalReads: Int { state.withLock { $0.reads.values.reduce(0, +) } }

    func save(_: PreparedAttachment, in _: UUID) async throws -> InputAttachment {
        throw AttachmentStoreError.missing
    }

    func data(for attachment: InputAttachment) async throws -> Data {
        try state.withLock { state in
            state.reads[attachment.id, default: 0] += 1
            guard !state.locked, let data = state.data[attachment.storagePath] else {
                throw AttachmentStoreError.missing
            }
            return data
        }
    }

    func extractedText(for attachment: InputAttachment) async throws -> String {
        try state.withLock { state in
            state.reads[attachment.id, default: 0] += 1
            guard !state.locked, let path = attachment.extractedTextPath, let text = state.text[path] else {
                throw AttachmentStoreError.missing
            }
            return text
        }
    }

    func fileURL(for _: InputAttachment) -> URL { URL(fileURLWithPath: "/dev/null") }
    func remove(_: InputAttachment) async throws {}
    func removeAll(conversationID _: UUID) async throws {}
    func sweep(keeping _: [UUID: Set<UUID>]) async throws {}
}

extension ChatMessage {
    /// A user message with attachments, as the runner builds one.
    static func user(_ text: String, with attachments: [InputAttachment]) -> ChatMessage {
        Self.user(text, attachments: attachments)
    }

    /// The text parts of the message, joined.
    var partsText: String {
        parts.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }

    /// The images in the message's parts.
    var partsImages: [ImageInput] {
        parts.compactMap { if case .image(let image) = $0 { image } else { nil } }
    }
}
