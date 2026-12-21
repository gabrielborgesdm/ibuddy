public import Foundation
public import IBuddyCore
public import IBuddyPluginSDK

/// A group of conversations.
///
/// Every installation has a project named "General".
public struct Project: Sendable, Hashable, Identifiable {
    /// The fixed id of the "General" project, so it's the same on every launch and device.
    public static let generalID = UUID(uuidString: "00000000-0000-0000-0000-000000000001") ?? UUID()
    /// The name of the project every installation starts with.
    public static let generalName = "General"

    public let id: UUID
    public var name: String
    public let createdAt: Date
    /// How many conversations the project holds.
    public var conversationCount: Int

    /// Creates a project value.
    public init(id: UUID, name: String, createdAt: Date, conversationCount: Int) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.conversationCount = conversationCount
    }
}

/// The model a conversation uses.
///
/// The name is saved with it so a title can still say which model it is when the account stops listing it.
public struct ModelChoice: Sendable, Hashable, Codable {
    /// The provider's id, for example `apple.foundation-model` or `openai.chatgpt`.
    public var providerID: String
    /// The model, for a provider with several. `nil` is the provider's own.
    public var modelID: String?
    /// The model's name as it was shown.
    public var displayName: String?

    /// Creates a choice.
    public init(providerID: String, modelID: String? = nil, displayName: String? = nil) {
        self.providerID = providerID
        self.modelID = modelID
        self.displayName = displayName
    }
}

/// A conversation as listed in history.
public struct Conversation: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let projectID: UUID
    /// The title, or `nil` until the first message or the user names it.
    public var title: String?
    public let createdAt: Date
    public var updatedAt: Date
    /// Whether restricted content was answered on the device, so this conversation never goes to the cloud.
    public var staysOnDevice: Bool
    /// The model this conversation uses, or `nil` until one is picked or its first message is sent.
    public var model: ModelChoice?

    /// Creates a conversation value.
    public init(
        id: UUID, projectID: UUID, title: String?, createdAt: Date, updatedAt: Date, staysOnDevice: Bool = false,
        model: ModelChoice? = nil
    ) {
        self.model = model
        self.id = id
        self.projectID = projectID
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.staysOnDevice = staysOnDevice
    }
}

/// Where an assistant message stands.
public enum MessageStatus: String, Sendable, Hashable, Codable {
    /// Still being written by the model.
    case streaming
    /// Finished.
    case complete
    /// The user (or the system) stopped it. The partial text is kept.
    case stopped
    /// The turn failed. The text is the user-presentable error.
    case failed
    /// The turn ran out of time in a quick action and continues in the app.
    case needsHandoff
}

/// Why a provider stopped a turn, as saved on the assistant message that was left unfinished.
///
/// The agent writes and reads `reason`, so the store doesn't need to know its shape.
public struct StoredStop: Sendable, Hashable {
    /// The reason and any provider issues, in the agent's encoding.
    public var reason: String
    /// The provider the stop offered instead, if any.
    public var offeredProviderID: String?
    /// Whether the stop's actions are over, because a later message was sent or the turn was answered.
    public var retired: Bool

    /// Creates a stop.
    public init(reason: String, offeredProviderID: String? = nil, retired: Bool = false) {
        self.reason = reason
        self.offeredProviderID = offeredProviderID
        self.retired = retired
    }
}

/// A message as saved in a conversation.
///
/// Every message records the data policy and trust of the content it was built from, so later turns can
/// keep restricted content on the device and treat untrusted content with care.
public struct StoredMessage: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let conversationID: UUID
    /// The order within the conversation, starting at 1.
    public let sequence: Int
    public var role: ChatRole
    public var content: String
    public var status: MessageStatus
    /// The provider that wrote an assistant message.
    public var providerID: String?
    public let createdAt: Date
    /// For a tool message, the id of the call it answers.
    public var toolCallID: String?
    /// For a tool message, the stable id of the tool.
    public var toolID: String?
    /// For a tool message, the name the model called it by.
    public var toolName: String?
    /// For a tool message, the arguments of the call, as JSON text.
    public var toolArguments: String?
    /// For a tool message, whether the call failed.
    public var toolIsError: Bool
    /// `false` when the content may only be seen by on-device models.
    public var cloudAllowed: Bool
    /// The source that restricted the content, when `cloudAllowed` is `false`.
    public var restrictedBy: String?
    /// Whether the content came from, or was built from, untrusted output.
    public var containsUntrusted: Bool
    /// Cards attached to the message.
    public var attachments: [IBuddyPluginSDK.Attachment]
    /// Why the provider stopped the turn, when it did.
    public var stop: StoredStop?
    /// The files the user attached to a user message.
    public var inputAttachments: [InputAttachment]
    /// The model that wrote an assistant message.
    public var modelID: String?
    /// The name of that model as it was shown.
    public var modelDisplayName: String?
    /// The web pages an answer cited, in the order first cited.
    public var sources: [WebCitation]
    /// The notes and files of connected sources an answer cited, in the order first cited.
    public var noteSources: [NoteCitation]
    /// For a user message, the ids of the tools its turn was limited to, or `nil` when it could use every tool.
    public var allowedTools: [String]?

    /// Creates a stored message value.
    public init(
        id: UUID, conversationID: UUID, sequence: Int, role: ChatRole, content: String, status: MessageStatus,
        providerID: String?, createdAt: Date, toolCallID: String?, toolID: String?, toolName: String?,
        toolArguments: String?, toolIsError: Bool, cloudAllowed: Bool, restrictedBy: String?,
        containsUntrusted: Bool, attachments: [IBuddyPluginSDK.Attachment], stop: StoredStop? = nil,
        inputAttachments: [InputAttachment] = [], modelID: String? = nil, modelDisplayName: String? = nil,
        sources: [WebCitation] = [], allowedTools: [String]? = nil,
        noteSources: [NoteCitation] = []
    ) {
        self.allowedTools = allowedTools
        self.sources = sources
        self.noteSources = noteSources
        self.inputAttachments = inputAttachments
        self.modelID = modelID
        self.modelDisplayName = modelDisplayName
        self.stop = stop
        self.id = id
        self.conversationID = conversationID
        self.sequence = sequence
        self.role = role
        self.content = content
        self.status = status
        self.providerID = providerID
        self.createdAt = createdAt
        self.toolCallID = toolCallID
        self.toolID = toolID
        self.toolName = toolName
        self.toolArguments = toolArguments
        self.toolIsError = toolIsError
        self.cloudAllowed = cloudAllowed
        self.restrictedBy = restrictedBy
        self.containsUntrusted = containsUntrusted
        self.attachments = attachments
    }
}

/// What to save when adding a message.
public struct NewMessage: Sendable, Hashable {
    public var role: ChatRole
    public var content: String
    public var status: MessageStatus
    public var providerID: String?
    public var toolCallID: String?
    public var toolID: String?
    public var toolName: String?
    public var toolArguments: String?
    public var toolIsError: Bool
    public var cloudAllowed: Bool
    public var restrictedBy: String?
    public var containsUntrusted: Bool
    public var attachments: [IBuddyPluginSDK.Attachment]
    public var stop: StoredStop?
    /// The files the user attached to a user message.
    public var inputAttachments: [InputAttachment]
    /// The model that wrote an assistant message.
    public var modelID: String?
    /// The name of that model as it was shown.
    public var modelDisplayName: String?
    /// For a user message, the ids of the tools its turn is limited to, or `nil` for every tool.
    public var allowedTools: [String]?

    /// Creates a message to save.
    public init(
        role: ChatRole, content: String, status: MessageStatus = .complete, providerID: String? = nil,
        toolCallID: String? = nil, toolID: String? = nil, toolName: String? = nil, toolArguments: String? = nil,
        toolIsError: Bool = false, cloudAllowed: Bool = true, restrictedBy: String? = nil,
        containsUntrusted: Bool = false, attachments: [IBuddyPluginSDK.Attachment] = [], stop: StoredStop? = nil,
        inputAttachments: [InputAttachment] = [], modelID: String? = nil, modelDisplayName: String? = nil,
        allowedTools: [String]? = nil
    ) {
        self.allowedTools = allowedTools
        self.inputAttachments = inputAttachments
        self.modelID = modelID
        self.modelDisplayName = modelDisplayName
        self.stop = stop
        self.role = role
        self.content = content
        self.status = status
        self.providerID = providerID
        self.toolCallID = toolCallID
        self.toolID = toolID
        self.toolName = toolName
        self.toolArguments = toolArguments
        self.toolIsError = toolIsError
        self.cloudAllowed = cloudAllowed
        self.restrictedBy = restrictedBy
        self.containsUntrusted = containsUntrusted
        self.attachments = attachments
    }
}

// A `nil` field means "leave as is", so these optional Booleans are deliberate three-state values.
// swiftlint:disable discouraged_optional_boolean
/// A change to a saved message.
///
/// Fields left `nil` stay as they are.
public struct MessageUpdate: Sendable, Hashable {
    public var content: String?
    public var status: MessageStatus?
    public var providerID: String?
    public var cloudAllowed: Bool?
    public var restrictedBy: String?
    public var containsUntrusted: Bool?
    public var attachments: [IBuddyPluginSDK.Attachment]?
    /// Replaces the saved stop.
    public var stop: StoredStop?
    /// Removes the saved stop.
    ///
    /// It takes effect only when `stop` is `nil`.
    public var clearStop: Bool
    /// The model that wrote the answer.
    public var modelID: String?
    /// The name of that model as it was shown.
    public var modelDisplayName: String?
    /// Replaces the web pages the answer cited.
    public var sources: [WebCitation]?
    /// Replaces the notes and files the answer cited.
    public var noteSources: [NoteCitation]?

    /// Creates an update.
    public init(
        content: String? = nil, status: MessageStatus? = nil, providerID: String? = nil,
        cloudAllowed: Bool? = nil, restrictedBy: String? = nil, containsUntrusted: Bool? = nil,
        attachments: [IBuddyPluginSDK.Attachment]? = nil, stop: StoredStop? = nil, clearStop: Bool = false,
        modelID: String? = nil, modelDisplayName: String? = nil, sources: [WebCitation]? = nil,
        noteSources: [NoteCitation]? = nil
    ) {
        self.sources = sources
        self.noteSources = noteSources
        self.modelID = modelID
        self.modelDisplayName = modelDisplayName
        self.stop = stop
        self.clearStop = clearStop
        self.content = content
        self.status = status
        self.providerID = providerID
        self.cloudAllowed = cloudAllowed
        self.restrictedBy = restrictedBy
        self.containsUntrusted = containsUntrusted
        self.attachments = attachments
    }
}

/// A store operation failed.
public enum StoreError: Error, Sendable, Hashable {
    case conversationNotFound(UUID)
    case messageNotFound(UUID)
    case projectNotFound(UUID)
    case appGroupUnavailable(String)
}
// swiftlint:enable discouraged_optional_boolean
