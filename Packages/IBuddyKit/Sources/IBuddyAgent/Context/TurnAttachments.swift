internal import Foundation
public import IBuddyCore
internal import IBuddyServices
internal import Synchronization

/// How much of a file the model was given, when it didn't all fit.
public struct TruncationNotice: Sendable, Hashable {
    /// One document that was cut.
    public struct File: Sendable, Hashable {
        /// The file's name.
        public let filename: String
        /// How many characters of its text the model received.
        public let includedCharacters: Int
        /// How many characters its text has.
        public let totalCharacters: Int

        /// Creates a file entry.
        public init(filename: String, includedCharacters: Int, totalCharacters: Int) {
            self.filename = filename
            self.includedCharacters = includedCharacters
            self.totalCharacters = totalCharacters
        }
    }

    /// The documents that were cut.
    public var files: [File]
    /// The name of an available, allowed model with a larger window, when there is one.
    public var largerModelName: String?

    /// Creates a notice.
    public init(files: [File], largerModelName: String? = nil) {
        self.files = files
        self.largerModelName = largerModelName
    }
}

/// Reads the attachments of one turn once, and turns them into what a provider receives.
///
/// The orchestrator calls ``preload(_:readsImages:)`` when the turn starts, with every message any model that
/// may serve the turn could keep. Each file is opened once, then and never again in the same turn, so a turn that
/// keeps running after the device locks (when the files can no longer be opened) still has what it read.
final class TurnAttachments: Sendable {
    /// What reading one attachment gave.
    private enum Loaded: Sendable {
        case image(ImageInput)
        case text(String)
        case missing
    }

    private let store: (any AttachmentStore)?
    private let loaded = Mutex<[UUID: Loaded]>([:])

    init(store: (any AttachmentStore)?) {
        self.store = store
    }

    /// Reads the files of every attachment in `messages`, leaving out images when no model reads them.
    ///
    /// A file read here isn't read again by ``resolve(_:readsImages:allowances:)``.
    func preload(_ messages: [ChatMessage], readsImages: Bool) async {
        for message in messages where message.role == .user {
            for attachment in message.attachments where readsImages || attachment.kind == .document {
                _ = await load(attachment)
            }
        }
    }

    /// `messages` with the parts of every message that has attachments.
    ///
    /// - Parameters:
    ///   - messages: The messages to send.
    ///   - readsImages: Whether the provider reads images. When it doesn't, an image is a short note.
    ///   - allowances: For a document that must be cut, how many characters of it to include.
    ///   - named: The ids of the attachments a tool may name, whose file names are added as untrusted data.
    /// - Returns: The messages, and the documents that were cut.
    func resolve(
        _ messages: [ChatMessage], readsImages: Bool, allowances: [UUID: Int], naming named: Set<UUID> = []
    ) async -> (messages: [ChatMessage], truncated: [TruncationNotice.File]) {
        var result: [ChatMessage] = []
        var truncated: [TruncationNotice.File] = []
        for message in messages {
            guard message.role == .user, !message.attachments.isEmpty else {
                result.append(message)
                continue
            }
            var resolved = message
            resolved.parts = await parts(of: message, readsImages: readsImages, allowances: allowances, cut: &truncated)
            resolved.parts += labels(of: message, naming: named)
            result.append(resolved)
        }
        return (result, truncated)
    }

    // MARK: Parts

    private func parts(
        of message: ChatMessage, readsImages: Bool, allowances: [UUID: Int], cut: inout [TruncationNotice.File]
    ) async -> [MessagePart] {
        var parts: [MessagePart] = []
        if !message.content.isEmpty { parts.append(.text(message.content)) }
        for attachment in message.attachments where attachment.kind == .document {
            parts.append(.text(await documentText(attachment, allowance: allowances[attachment.id], cut: &cut)))
        }
        for attachment in message.attachments where attachment.kind == .image {
            parts.append(await imagePart(attachment, readsImages: readsImages))
        }
        return parts
    }

    /// The ids of the attachments a tool may name, each with its file name as untrusted data.
    ///
    /// The id is IBuddy's.
    private func labels(of message: ChatMessage, naming named: Set<UUID>) -> [MessagePart] {
        let labelled = message.attachments.filter { named.contains($0.id) }
        guard !labelled.isEmpty else { return [] }
        return labelled.map {
            .text(
                "Attachment id \(ToolAttachments.shortID($0.id)): "
                    + UntrustedContentWrapper.wrap($0.filename, source: "attachment name"))
        }
    }

    private func documentText(
        _ attachment: InputAttachment, allowance: Int?, cut: inout [TruncationNotice.File]
    ) async -> String {
        let source = "attachment: \(attachment.filename)"
        guard case .text(let text) = await load(attachment) else {
            return UntrustedContentWrapper.wrap(
                "[attachment no longer available: \(attachment.filename)]", source: source)
        }
        if text.isEmpty {
            return UntrustedContentWrapper.wrap("[no text could be read from \(attachment.filename)]", source: source)
        }
        guard let allowance, allowance < text.count else { return UntrustedContentWrapper.wrap(text, source: source) }
        cut.append(
            TruncationNotice.File(
                filename: attachment.filename, includedCharacters: allowance, totalCharacters: text.count))
        let notice = "\n[truncated: \(allowance) of \(text.count) characters of \(attachment.filename) included]"
        return UntrustedContentWrapper.wrap(String(text.prefix(allowance)) + notice, source: source)
    }

    private func imagePart(_ attachment: InputAttachment, readsImages: Bool) async -> MessagePart {
        // The file name came with the file, so the notes carry it as untrusted data, like a document's text.
        let source = "attachment: \(attachment.filename)"
        guard readsImages else {
            return .text(UntrustedContentWrapper.wrap("[image omitted: \(attachment.filename)]", source: source))
        }
        guard case .image(let image) = await load(attachment) else {
            return .text(
                UntrustedContentWrapper.wrap("[attachment no longer available: \(attachment.filename)]", source: source)
            )
        }
        return .image(image)
    }

    // MARK: Reading

    private func load(_ attachment: InputAttachment) async -> Loaded {
        if let known = loaded.withLock({ $0[attachment.id] }) { return known }
        let result = await read(attachment)
        loaded.withLock { $0[attachment.id] = result }
        return result
    }

    private func read(_ attachment: InputAttachment) async -> Loaded {
        guard let store else { return .missing }
        do {
            switch attachment.kind {
            case .image:
                let data = try await store.data(for: attachment)
                let isPNG = attachment.storagePath.lowercased().hasSuffix(".png")
                return .image(
                    ImageInput(
                        filename: attachment.filename, mediaType: isPNG ? "image/png" : "image/jpeg", data: data))
            case .document:
                return .text(try await store.extractedText(for: attachment))
            }
        } catch {
            return .missing
        }
    }
}
