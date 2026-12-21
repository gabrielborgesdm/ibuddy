public import Foundation
internal import IBuddyCore
public import IBuddyPluginSDK
internal import Synchronization

/// Conversation files held in memory, read by id and only from the conversation they were sent in.
///
/// A file added without a `prepared` copy has the same bytes as both versions.
public final class FakeConversationFiles: ConversationFileReading, Sendable {
    private let stored = Mutex<[UUID: [UUID: [ConversationFileVersion: ConversationFileContents]]]>([:])
    private let failure = Mutex<ConversationFileError?>(nil)

    /// Creates an empty store.
    public init() {}

    /// Keeps a file in `conversation` and describes it, as the conversation's context would.
    @discardableResult
    public func add(
        _ name: String, bytes: Data, typeIdentifier: String = "public.png", to conversation: UUID,
        includesLocation: Bool = false, isOriginal: Bool = true, prepared: Data? = nil
    ) -> ConversationFile {
        let id = UUID()
        stored.withLock {
            $0[conversation, default: [:]][id] = [
                .original: ConversationFileContents(name: name, typeIdentifier: typeIdentifier, data: bytes),
                .prepared: ConversationFileContents(
                    name: name, typeIdentifier: typeIdentifier, data: prepared ?? bytes),
            ]
        }
        return ConversationFile(
            id: id, name: name, typeIdentifier: typeIdentifier, size: bytes.count, includesLocation: includesLocation,
            isOriginal: isOriginal, originalTypeIdentifier: FileTypeSniffer.typeIdentifier(of: bytes))
    }

    /// Makes every read throw `error` (for example ``ConversationFileError/unavailable``, a locked iPhone), or none
    /// again with `nil`.
    public func fail(with error: ConversationFileError?) { failure.withLock { $0 = error } }

    public func file(
        _ id: UUID, in conversation: UUID, version: ConversationFileVersion
    ) async throws
        -> ConversationFileContents
    {
        if let error = failure.withLock({ $0 }) { throw error }
        guard let found = stored.withLock({ $0[conversation]?[id]?[version] }) else {
            throw ConversationFileError.notInConversation
        }
        return found
    }
}
