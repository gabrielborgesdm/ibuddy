public import Foundation
public import IBuddyCore
public import IBuddyPluginSDK

/// Reads the files of a conversation from the conversation store and the attachment store.
///
/// A file is read only when its id is one of the attachments of that conversation's messages, whatever the caller
/// passes. A plugin that writes a sent photo somewhere (a vault) reads the original through this, after the user
/// approved the save.
public struct StoredConversationFiles: ConversationFileReading {
    private let attachments: @Sendable (UUID) async throws -> [InputAttachment]
    private let data: @Sendable (InputAttachment, ConversationFileVersion) async throws -> Data

    /// Reads through closures: `attachments` lists a conversation's attachments, `data` reads one version of one.
    public init(
        attachments: @escaping @Sendable (UUID) async throws -> [InputAttachment],
        data: @escaping @Sendable (InputAttachment, ConversationFileVersion) async throws -> Data
    ) {
        self.attachments = attachments
        self.data = data
    }

    /// Reads from the app's stores: the prepared copy or the original of a photo, or the file itself.
    public init(store: ConversationStore, files: any AttachmentStore) {
        self.init(
            attachments: { conversation in try await store.messages(in: conversation).flatMap(\.inputAttachments) },
            data: { attachment, version in
                switch version {
                case .prepared: try await files.data(for: attachment)
                case .original: try await files.originalData(for: attachment)
                }
            })
    }

    public func file(
        _ id: UUID, in conversation: UUID, version: ConversationFileVersion
    ) async throws
        -> ConversationFileContents
    {
        guard let attachment = try await attachments(conversation).first(where: { $0.id == id }) else {
            throw ConversationFileError.notInConversation
        }
        let bytes: Data
        do {
            bytes = try await data(attachment, version)
        } catch AttachmentStoreError.missing {
            throw ConversationFileError.missing
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Protected data that isn't available (the iPhone is locked) or any other read error: the file may be
            // there, so it is not reported as gone.
            throw ConversationFileError.unavailable
        }
        return ConversationFileContents(
            name: attachment.filename, typeIdentifier: attachment.typeIdentifier, data: bytes)
    }
}
