public import Foundation
internal import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices

/// One thing in the conversation view.
public struct ChatItem: Identifiable, Sendable {
    /// What the item shows.
    public enum Content: Sendable {
        /// What the user wrote.
        case user(String)
        /// What the assistant wrote, as markdown.
        case assistant(String)
        /// Cards a tool produced, and the buttons that go with them.
        case attachments([Attachment], actions: [ToolAction])
        /// A failure the user can read.
        case error(String)
    }

    /// How an assistant answer ended up.
    public enum State: Sendable, Hashable {
        /// Still arriving.
        case streaming
        /// Finished.
        case complete
        /// The user stopped it. The partial text is kept.
        case stopped
    }

    public let id: UUID
    /// What the item shows.
    public var content: Content
    /// How the item ended up.
    ///
    /// Only meaningful for assistant answers.
    public var state: State

    /// Creates an item.
    public init(id: UUID = UUID(), content: Content, state: State = .complete) {
        self.id = id
        self.content = content
        self.state = state
    }

    /// Whether this is an assistant answer that arrived in full.
    var isFinishedAnswer: Bool {
        if case .assistant = content { state == .complete } else { false }
    }

    /// The text of an assistant answer, or `nil` for anything else.
    public var assistantText: String? {
        if case .assistant(let text) = content { text } else { nil }
    }
}

extension ChatItem {
    /// The items that show a saved conversation.
    ///
    /// Tool messages become cards, assistant messages their text, and failed answers the error they saved.
    public static func items(from stored: [StoredMessage]) -> [ChatItem] {
        stored.compactMap { message in
            switch message.role {
            case .system:
                return nil
            case .user:
                return ChatItem(id: message.id, content: .user(message.content))
            case .assistant:
                if message.status == .failed { return ChatItem(id: message.id, content: .error(message.content)) }
                return ChatItem(
                    id: message.id, content: .assistant(message.content),
                    state: message.status == .stopped || message.status == .needsHandoff ? .stopped : .complete)
            case .tool:
                guard !message.attachments.isEmpty else { return nil }
                return ChatItem(id: message.id, content: .attachments(message.attachments, actions: []))
            }
        }
    }
}
