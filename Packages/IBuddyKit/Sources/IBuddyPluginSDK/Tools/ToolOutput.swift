public import Foundation
public import IBuddyCore

/// Something the user can tap in a result card.
public enum ToolAction: Sendable, Hashable {
    /// Opens the app's page in the system Settings app.
    case openSettings
    /// Opens a URL.
    case openURL(label: String, url: URL)
}

/// A structured result the plugin draws as a card below the assistant message.
public struct Attachment: Sendable, Hashable, Codable, Identifiable {
    /// A unique id.
    public let id: UUID
    /// Selects the ``ResultRenderer`` that draws the card, for example `reminders.list`.
    public let kind: String
    /// The title of the generic card.
    public let title: String
    /// The summary of the generic card.
    public let summary: String?
    /// The data the renderer draws.
    public let payload: JSONValue

    /// Creates an attachment.
    public init(
        id: UUID = UUID(),
        kind: String,
        title: String,
        summary: String? = nil,
        payload: JSONValue = .null
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.payload = payload
    }
}

/// What a tool returns.
public struct ToolOutput: Sendable, Hashable {
    /// What the model reads.
    public var forModel: JSONValue
    /// Cards to show the user.
    public var attachments: [Attachment]
    /// Buttons to show the user.
    public var actions: [ToolAction]
    /// Whether the call failed.
    ///
    /// The model reads an error result and may recover.
    public var isError: Bool
    /// Set when a permission is needed but can only be requested in the app, not from where the turn runs.
    public var needsForegroundPermission: SystemPermission?
    /// A per-result trust claim.
    ///
    /// It can only make the result stricter than the tool's declared trust.
    public var trust: OutputTrust?
    /// A per-result data policy. `false` restricts the result to on-device models. `nil` makes no claim.
    public var cloudAllowed: Bool?  // swiftlint:disable:this discouraged_optional_boolean

    /// Creates an output.
    public init(
        forModel: JSONValue,
        attachments: [Attachment] = [],
        actions: [ToolAction] = [],
        isError: Bool = false,
        trust: OutputTrust? = nil,
        cloudAllowed: Bool? = nil  // swiftlint:disable:this discouraged_optional_boolean
    ) {
        self.forModel = forModel
        self.attachments = attachments
        self.actions = actions
        self.isError = isError
        self.trust = trust
        self.cloudAllowed = cloudAllowed
    }

    /// A failure the model can read and explain to the user.
    public static func error(_ message: String, actions: [ToolAction] = []) -> Self {
        Self(forModel: .object(["error": .string(message)]), actions: actions, isError: true)
    }
}
