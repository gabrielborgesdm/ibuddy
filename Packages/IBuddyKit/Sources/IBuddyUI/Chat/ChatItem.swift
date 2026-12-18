public import Foundation
public import IBuddyAgent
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
        /// A provider couldn't serve the turn. The card says why and what can be done.
        case stop(StopCard)
    }

    /// A stopped turn as the conversation shows it.
    public struct StopCard: Sendable, Hashable {
        /// Why the turn stopped, and what is offered.
        public var stop: ProviderStop
        /// Whether its actions still work.
        ///
        /// They end when the turn is answered or the user sends another message.
        public var isLive: Bool
        /// Whether the user opened Manage usage from the card, so it offers Retry too.
        public var openedManageUsage = false

        /// Creates a card.
        public init(stop: ProviderStop, isLive: Bool = true) {
            self.stop = stop
            self.isLive = isLive
        }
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

    var isStop: Bool {
        if case .stop = content { true } else { false }
    }

    /// The text of an assistant answer, or `nil` for anything else.
    public var assistantText: String? {
        if case .assistant(let text) = content { text } else { nil }
    }
}

extension ChatItem {
    /// The items that show a saved conversation.
    ///
    /// Tool messages become cards, assistant messages their text, failed answers the error they saved, and a
    /// message that carries a stop gets its card after its text.
    public static func items(from stored: [StoredMessage]) -> [ChatItem] {
        stored.flatMap { message -> [ChatItem] in
            switch message.role {
            case .system:
                return []
            case .user:
                return [ChatItem(id: message.id, content: .user(message.content))]
            case .assistant:
                if message.status == .failed { return [ChatItem(id: message.id, content: .error(message.content))] }
                var items: [ChatItem] = []
                if !message.content.isEmpty || message.stop == nil && message.status != .stopped {
                    items.append(
                        ChatItem(
                            id: message.id, content: .assistant(message.content),
                            state: message.status == .stopped || message.status == .needsHandoff ? .stopped : .complete)
                    )
                }
                if let saved = message.providerStop {
                    items.append(ChatItem(content: .stop(StopCard(stop: saved.stop, isLive: saved.isLive))))
                }
                return items
            case .tool:
                guard !message.attachments.isEmpty else { return [] }
                return [ChatItem(id: message.id, content: .attachments(message.attachments, actions: []))]
            }
        }
    }
}
