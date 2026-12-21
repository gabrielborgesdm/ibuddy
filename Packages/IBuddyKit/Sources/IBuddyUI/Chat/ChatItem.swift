public import Foundation
public import IBuddyAgent
internal import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices

/// What an answer's action row says about the model that wrote it.
public enum ModelLabel {
    /// "On this iPhone" for the on-device model, else the model's name, else the provider's.
    public static func text(for model: ModelChoice?) -> String {
        guard let model else { return "" }
        if model.providerID == ProviderID.appleOnDevice.rawValue {
            return String(localized: "model.subtitle.onDevice", bundle: .module)
        }
        if let name = model.displayName ?? model.modelID { return name }
        return model.providerID == ProviderID.chatGPT.rawValue
            ? String(localized: "model.title.chatGPT", bundle: .module) : model.providerID
    }
}

/// One thing in the conversation view.
public struct ChatItem: Identifiable, Sendable {
    /// What the item shows.
    public enum Content: Sendable {
        /// What the user wrote, and the files that came with it.
        case user(String, attachments: [InputAttachment] = [])
        /// What the assistant wrote, as markdown.
        case assistant(String)
        /// Cards a tool produced, and the buttons that go with them.
        case attachments([Attachment], actions: [ToolAction])
        /// A failure the user can read.
        case error(String)
        /// A provider couldn't serve the turn. The card says why and what can be done.
        case stop(StopCard)
        /// Part of a file was left out because it didn't fit the model's window.
        case truncation(TruncationNotice)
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
    /// The plugin that produced the cards of an ``Content/attachments(_:actions:)`` item, when it is known.
    public var pluginID: String?
    /// How the item ended up.
    ///
    /// Only meaningful for assistant answers.
    public var state: State
    /// The model that wrote an assistant answer.
    ///
    /// It can differ from the one in the title, for example after a stopped turn was answered with the offer.
    public var model: ModelChoice?
    /// The web pages an assistant answer cited.
    ///
    /// The turn's Sources gathers them from all its answers.
    var sources: [WebCitation] = []
    /// The notes and files an assistant answer cited.
    var noteSources: [NoteCitation] = []
    /// Why the search that this answer rests on matched words only.
    ///
    /// Kept in memory: it isn't saved.
    var wordsOnlyReason: WordsOnlyReason?

    /// Creates an item.
    public init(id: UUID = UUID(), content: Content, state: State = .complete, model: ModelChoice? = nil) {
        self.id = id
        self.content = content
        self.state = state
        self.model = model
    }

    /// Whether this is an assistant answer that arrived in full.
    var isFinishedAnswer: Bool {
        if case .assistant = content { state == .complete } else { false }
    }

    /// The files a user message carries, or none.
    var sentAttachments: [InputAttachment] {
        if case .user(_, let attachments) = content { attachments } else { [] }
    }

    var isUserMessage: Bool { isUser }

    var isUser: Bool {
        if case .user = content { true } else { false }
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
                return [
                    ChatItem(id: message.id, content: .user(message.content, attachments: message.inputAttachments))
                ]
            case .assistant:
                if message.status == .failed { return [ChatItem(id: message.id, content: .error(message.content))] }
                var items: [ChatItem] = []
                if !message.content.isEmpty || message.stop == nil && message.status != .stopped {
                    var answer = ChatItem(
                        id: message.id, content: .assistant(message.content),
                        state: message.status == .stopped || message.status == .needsHandoff ? .stopped : .complete,
                        model: message.providerID.map {
                            ModelChoice(
                                providerID: $0, modelID: message.modelID, displayName: message.modelDisplayName)
                        })
                    answer.sources = message.sources
                    answer.noteSources = message.noteSources
                    items.append(answer)
                }
                if let saved = message.providerStop {
                    items.append(ChatItem(content: .stop(StopCard(stop: saved.stop, isLive: saved.isLive))))
                }
                return items
            case .tool:
                guard !message.attachments.isEmpty else { return [] }
                var item = ChatItem(id: message.id, content: .attachments(message.attachments, actions: []))
                item.pluginID = message.toolID.flatMap(ToolID.init(rawValue:))?.pluginID
                return [item]
            }
        }
    }
}
