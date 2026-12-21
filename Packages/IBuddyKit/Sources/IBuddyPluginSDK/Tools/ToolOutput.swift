public import Foundation
public import IBuddyCore

/// Something the user can tap in a result card.
public enum ToolAction: Sendable, Hashable {
    /// Opens the app's page in the system Settings app.
    case openSettings
    /// Opens a URL.
    case openURL(label: String, url: URL)
    /// Opens Settings › Sources inside IBuddy.
    case openSources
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

/// An image a tool returns for the model to look at.
///
/// The agent prepares it like an attached photo: at most 2048 px, re-encoded without metadata. A model that
/// can't read images gets ``name``, ``context`` and ``text`` instead.
public struct ToolImage: Sendable, Hashable {
    /// The encoded image.
    public var data: Data
    /// The file's name, such as `visa.png`.
    public var name: String
    /// What the image is in, such as the title of the note that shows it.
    public var context: String?
    /// Text read from the image, when there is some.
    public var text: String?

    /// Creates an image.
    public init(data: Data, name: String, context: String? = nil, text: String? = nil) {
        self.data = data
        self.name = name
        self.context = context
        self.text = text
    }
}

/// A document a tool's text points to with a link `ibuddy-source://<key>`.
///
/// The agent replaces `key` with an id it issues for the turn, and only ids it issued open anything.
public struct SourceCitation: Sendable, Hashable, Codable {
    /// What kind of source it is.
    public enum Kind: String, Sendable, Hashable, Codable {
        case note, file
    }

    /// The key the tool used in the link.
    public var key: String
    /// A note or a file.
    public var kind: Kind
    /// The title shown in the chip and in Sources.
    public var title: String
    /// The id of the source that holds it.
    public var sourceID: String
    /// The id of the document inside the source.
    public var documentID: String
    /// The section it points to, such as a heading.
    public var section: String?
    /// The page it points to.
    public var page: Int?

    /// Creates a citation.
    public init(
        key: String, kind: Kind, title: String, sourceID: String, documentID: String, section: String? = nil,
        page: Int? = nil
    ) {
        self.key = key
        self.kind = kind
        self.title = title
        self.sourceID = sourceID
        self.documentID = documentID
        self.section = section
        self.page = page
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
    /// Images for the model to look at, next to the text.
    public var images: [ToolImage]
    /// The documents the text links to.
    public var citations: [SourceCitation]
    /// Why a search matched by words only, when it did.
    ///
    /// The chat says so once under the answer.
    public var wordsOnlyReason: WordsOnlyReason?
    /// Whether the call failed.
    ///
    /// The model reads an error result and may recover.
    public var isError: Bool
    /// Set when a permission is needed but can only be requested in the app, not from where the turn runs.
    public var needsForegroundPermission: SystemPermission?
    /// Set when the call can only be confirmed in the app, not from where the turn runs (Siri's dialog is too small).
    public var needsApp: Bool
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
        needsApp: Bool = false,
        trust: OutputTrust? = nil,
        cloudAllowed: Bool? = nil,  // swiftlint:disable:this discouraged_optional_boolean
        images: [ToolImage] = [],
        citations: [SourceCitation] = [],
        wordsOnlyReason: WordsOnlyReason? = nil
    ) {
        self.wordsOnlyReason = wordsOnlyReason
        self.forModel = forModel
        self.attachments = attachments
        self.actions = actions
        self.images = images
        self.citations = citations
        self.isError = isError
        self.needsApp = needsApp
        self.trust = trust
        self.cloudAllowed = cloudAllowed
    }

    /// A failure the model can read and explain to the user.
    public static func error(_ message: String, actions: [ToolAction] = []) -> Self {
        Self(forModel: .object(["error": .string(message)]), actions: actions, isError: true)
    }
}
