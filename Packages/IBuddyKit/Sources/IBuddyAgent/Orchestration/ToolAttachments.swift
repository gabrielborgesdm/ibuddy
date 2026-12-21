internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK

/// The files of a conversation, as tools and the model name them (design decisions 19 and 21 of
/// `add-obsidian-knowledge`).
enum ToolAttachments {
    /// The short id the model names an attachment by.
    static func shortID(_ id: UUID) -> String { String(id.uuidString.prefix(8)).lowercased() }

    /// The ids of every attachment the user sent in `messages`, for labelling them in the request.
    static func ids(in messages: [ChatMessage]) -> Set<UUID> {
        Set(messages.filter { $0.role == .user }.flatMap { $0.attachments.map(\.id) })
    }
}
