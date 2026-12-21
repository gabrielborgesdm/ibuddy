public import Foundation
public import IBuddyCore

/// A file the user sent in a conversation, with its bytes.
public struct ConversationFileContents: Sendable, Hashable {
    /// The name shown in the conversation.
    public let name: String
    /// The uniform type identifier.
    public let typeIdentifier: String
    /// The bytes that were asked for: the prepared copy or the original.
    public let data: Data

    /// Creates the contents of a file.
    public init(name: String, typeIdentifier: String, data: Data) {
        self.name = name
        self.typeIdentifier = typeIdentifier
        self.data = data
    }
}

/// Which stored copy of a file to read.
public enum ConversationFileVersion: Sendable, Hashable {
    /// The copy models get: an image downscaled and without metadata, or the document as it was kept.
    case prepared
    /// The file as the user sent it, with an image's full resolution and metadata (its location). It is the prepared
    /// copy for a message sent before originals were kept.
    case original
}

/// Reads a file the user sent, by its id, and only from the conversation named.
///
/// A plugin never holds one: a tool reads through ``ToolContext/fileReader``, which only an approved call has and
/// which is bound to its own conversation and to the files that call was shown (``ApprovedConversationFiles``).
/// The app's implementation checks the id again against the conversation's own messages, whatever it is passed.
public protocol ConversationFileReading: Sendable {
    /// The file `id` from `conversation`, as `version`.
    ///
    /// - Throws: ``ConversationFileError`` when the file isn't in the conversation, is gone, or can't be read now.
    func file(
        _ id: UUID, in conversation: UUID, version: ConversationFileVersion
    ) async throws
        -> ConversationFileContents
}

/// Why a conversation's file couldn't be read.
public enum ConversationFileError: Error, Sendable, Hashable {
    /// The conversation has no file with that id.
    case notInConversation
    /// The file was deleted.
    case missing
    /// The file exists but can't be read now, such as while the iPhone is locked. Trying again later may work.
    case unavailable
}

extension ConversationFileError: UserFacingError {
    public var userMessageKey: String {
        switch self {
        case .notInConversation: "error.conversationFile.notInConversation"
        case .missing: "error.conversationFile.missing"
        case .unavailable: "error.conversationFile.unavailable"
        }
    }
}

/// The files one approved tool call may read.
///
/// It is bound to the call's conversation and to the ids in its ``ToolContext/conversationFiles``: any other id or
/// conversation throws ``ConversationFileError/notInConversation`` before the reader is asked.
public struct ApprovedConversationFiles: Sendable, Hashable {
    private let reader: any ConversationFileReading
    /// The conversation the call belongs to.
    public let conversation: UUID
    /// The ids the call may read.
    public let ids: Set<UUID>

    init(reader: any ConversationFileReading, conversation: UUID, ids: Set<UUID>) {
        self.reader = reader
        self.conversation = conversation
        self.ids = ids
    }

    /// The file `id` as `version`.
    ///
    /// - Throws: ``ConversationFileError``.
    public func file(_ id: UUID, version: ConversationFileVersion) async throws -> ConversationFileContents {
        guard ids.contains(id) else { throw ConversationFileError.notInConversation }
        return try await reader.file(id, in: conversation, version: version)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.conversation == rhs.conversation && lhs.ids == rhs.ids }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(conversation)
        hasher.combine(ids)
    }
}

/// Reads nothing: used where the app gives no conversation files.
public struct UnavailableConversationFiles: ConversationFileReading {
    /// Creates the reader.
    public init() {}

    public func file(_: UUID, in _: UUID, version _: ConversationFileVersion) async throws -> ConversationFileContents {
        throw ConversationFileError.notInConversation
    }
}
