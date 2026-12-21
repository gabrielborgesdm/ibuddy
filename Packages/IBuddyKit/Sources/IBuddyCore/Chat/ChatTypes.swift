public import Foundation

/// A tool the model asked to run.
public struct ToolCall: Sendable, Hashable, Codable {
    /// Identifies this call, so its result can be matched to it.
    public let id: String
    /// The tool name as the model saw it (possibly qualified with the plugin id).
    public let name: String
    /// The arguments, as structured JSON.
    public let arguments: JSONValue

    /// Creates a tool call.
    public init(id: String, name: String, arguments: JSONValue) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

/// An image a tool returned for the model to look at, already prepared.
///
/// It is never saved with the conversation: it lives only for the turn that produced it.
public struct ToolResultImage: Sendable, Hashable {
    /// The picture.
    public let image: ImageInput
    /// What the image is in, such as the title of the note that shows it.
    public let context: String?
    /// Text read from the image, when there is some.
    public let text: String?

    /// Creates an image of a tool result.
    public init(image: ImageInput, context: String? = nil, text: String? = nil) {
        self.image = image
        self.context = context
        self.text = text
    }

    /// What a model that can't see the image is told instead: its name, where it is and the text read from it.
    public var note: String {
        var note = "[image \(image.filename)"
        if let context, !context.isEmpty { note += ", in \(context)" }
        if let text, !text.isEmpty { note += ". Text in the image: \(text)" }
        return note + "]"
    }
}

/// The result of a tool call, as it is given back to the model.
public struct ToolResultPayload: Sendable, Hashable, Codable {
    /// The id of the ``ToolCall`` this answers.
    public let callID: String
    /// The tool name as the model saw it.
    public let name: String
    /// The text the model reads.
    ///
    /// Untrusted output is already wrapped when it gets here.
    public let content: String
    /// Whether the call failed.
    ///
    /// The model reads an error result and may recover.
    public let isError: Bool
    /// Images the model looks at next to the text.
    ///
    /// They are not saved: a conversation that is loaded again has the text only.
    public let images: [ToolResultImage]
    /// What ``content`` reads like once the images are written as notes, when that isn't just the notes after it.
    ///
    /// The agent fills it for an untrusted result: the notes carry the image's name, its context and the text read
    /// in it, which is as untrusted as the rest, so they go inside the same wrapper and are defused the same way.
    public let contentWithoutImages: String?

    /// Creates a tool result.
    public init(
        callID: String, name: String, content: String, isError: Bool = false, images: [ToolResultImage] = [],
        contentWithoutImages: String? = nil
    ) {
        self.callID = callID
        self.name = name
        self.content = content
        self.isError = isError
        self.images = images
        self.contentWithoutImages = contentWithoutImages
    }

    private enum CodingKeys: String, CodingKey {
        case callID, name, content, isError
    }

    /// Creates a result from stored data, which has no images.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        callID = try container.decode(String.self, forKey: .callID)
        name = try container.decode(String.self, forKey: .name)
        content = try container.decode(String.self, forKey: .content)
        isError = try container.decode(Bool.self, forKey: .isError)
        images = []
        contentWithoutImages = nil
    }

    /// Writes the result without its images.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(callID, forKey: .callID)
        try container.encode(name, forKey: .name)
        try container.encode(content, forKey: .content)
        try container.encode(isError, forKey: .isError)
    }

    /// The result with `images` replaced by short notes in the text, for a model that can't see them or a
    /// request that has no room for them.
    public func withoutImages() -> Self {
        guard !images.isEmpty else { return self }
        let notes = images.map(\.note).joined(separator: "\n")
        return Self(
            callID: callID, name: name, content: contentWithoutImages ?? content + "\n" + notes, isError: isError)
    }
}

/// Who wrote a ``ChatMessage``.
public enum ChatRole: String, Sendable, Hashable, Codable {
    case system, user, assistant, tool
}

/// One message in the history sent to a model.
public struct ChatMessage: Sendable, Hashable, Codable {
    /// Who wrote it.
    public var role: ChatRole
    /// The text.
    ///
    /// Empty for an assistant message that only requests tools.
    public var content: String
    /// For an assistant message, the tools it requested.
    public var toolCalls: [ToolCall]
    /// For a tool message, the result being returned.
    public var toolResult: ToolResultPayload?
    /// Files attached to a user message.
    public var attachments: [InputAttachment]
    /// What a provider receives for this message, in order, when it carries more than text.
    ///
    /// Filled only while a request is built, from the attachments. It is never saved or encoded, so image bytes
    /// can't end up in a log or a store by accident. When it is empty, providers use ``content``.
    public var parts: [MessagePart]
    /// Whether this message may be sent to a cloud provider.
    ///
    /// `false` when it holds, or was built from, content a plugin or a result restricted to the device.
    public var cloudAllowed: Bool
    /// The source that restricted this message, when `cloudAllowed` is `false`.
    public var restrictedBy: String?
    /// Whether this message belongs to a turn that received untrusted content.
    public var containsUntrusted: Bool

    /// Creates a message.
    public init(
        role: ChatRole,
        content: String,
        toolCalls: [ToolCall] = [],
        toolResult: ToolResultPayload? = nil,
        attachments: [InputAttachment] = [],
        parts: [MessagePart] = [],
        cloudAllowed: Bool = true,
        restrictedBy: String? = nil,
        containsUntrusted: Bool = false
    ) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolResult = toolResult
        self.attachments = attachments
        self.parts = parts
        self.cloudAllowed = cloudAllowed
        self.restrictedBy = restrictedBy
        self.containsUntrusted = containsUntrusted
    }

    private enum CodingKeys: String, CodingKey {
        case role, content, toolCalls, toolResult, attachments, cloudAllowed, restrictedBy, containsUntrusted
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            role: try container.decode(ChatRole.self, forKey: .role),
            content: try container.decode(String.self, forKey: .content),
            toolCalls: try container.decode([ToolCall].self, forKey: .toolCalls),
            toolResult: try container.decodeIfPresent(ToolResultPayload.self, forKey: .toolResult),
            attachments: try container.decode([InputAttachment].self, forKey: .attachments),
            cloudAllowed: try container.decode(Bool.self, forKey: .cloudAllowed),
            restrictedBy: try container.decodeIfPresent(String.self, forKey: .restrictedBy),
            containsUntrusted: try container.decode(Bool.self, forKey: .containsUntrusted))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(role, forKey: .role)
        try container.encode(content, forKey: .content)
        try container.encode(toolCalls, forKey: .toolCalls)
        try container.encodeIfPresent(toolResult, forKey: .toolResult)
        try container.encode(attachments, forKey: .attachments)
        try container.encode(cloudAllowed, forKey: .cloudAllowed)
        try container.encodeIfPresent(restrictedBy, forKey: .restrictedBy)
        try container.encode(containsUntrusted, forKey: .containsUntrusted)
    }

    /// A system message.
    public static func system(_ content: String) -> Self { .init(role: .system, content: content) }
    /// A user message.
    public static func user(_ content: String, attachments: [InputAttachment] = []) -> Self {
        .init(role: .user, content: content, attachments: attachments)
    }
    /// An assistant message, optionally requesting tools.
    public static func assistant(_ content: String, toolCalls: [ToolCall] = []) -> Self {
        .init(role: .assistant, content: content, toolCalls: toolCalls)
    }
    /// A tool message returning `result` to the model.
    public static func tool(_ result: ToolResultPayload) -> Self {
        .init(role: .tool, content: result.content, toolResult: result)
    }
}

/// A tool as the model sees it.
public struct ToolDefinition: Sendable, Hashable, Codable {
    /// The name the model calls it by.
    public let name: String
    /// What the tool does, for the model.
    public let description: String
    /// The arguments it accepts.
    public let parameters: JSONSchema

    /// Creates a tool definition.
    public init(name: String, description: String, parameters: JSONSchema) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}

/// Whether the model must call a tool before it answers.
public enum ToolUse: Sendable, Hashable {
    /// The model decides whether to call a tool.
    case auto
    /// The model's first response after the user's message must be a choice: open a group of tools, call the
    /// tool of a group that is already open, or answer without tools.
    ///
    /// Only with ``ChatRequest/toolGroups``, and only for a provider that declares
    /// ``ProviderCapabilities/supportsToolGroups``, which must honour it.
    case chooseFirst
    /// The model's first response after the user's message must be a call to one of these tools, and after
    /// the call it is free to answer or call any offered tool.
    case required(toolNames: [String])
}

/// A request to a model provider: the whole conversation so far, and the tools on offer.
public struct ChatRequest: Sendable, Hashable {
    /// Identifies the turn this request belongs to.
    ///
    /// Every request of one turn carries the same id.
    public let turnID: UUID
    /// The history, oldest first, starting with the system context.
    public var messages: [ChatMessage]
    /// The tools offered.
    ///
    /// Empty when the provider doesn't support tools.
    public var tools: [ToolDefinition]
    /// The model to use, when the provider has more than one and the conversation chose one.
    ///
    /// `nil` means the provider's own default.
    public var modelID: String?
    /// Whether the model may search the web while it answers.
    ///
    /// Set only for a provider that declares ``ProviderCapabilities/supportsWebSearch``. The model decides
    /// whether to search.
    public var webSearch: Bool
    /// Whether the model may answer without calling a tool.
    ///
    /// It is ``ToolUse/required(toolNames:)`` only for a provider that declares
    /// ``ProviderCapabilities/supportsForcedToolCalls``, and ``ToolUse/chooseFirst`` only for one that declares
    /// ``ProviderCapabilities/supportsToolGroups``. Either applies only to the first response after the user's
    /// message.
    public var toolUse: ToolUse
    /// The groups of ``tools`` the model opens on demand.
    ///
    /// Empty unless the provider declares ``ProviderCapabilities/supportsToolGroups``. The rules of a request
    /// with groups:
    /// - every name in a group's ``ToolGroup/toolNames`` is one of the request's ``tools``;
    /// - a tool is in at most one group;
    /// - a tool in no group is always open, and counts toward ``ProviderCapabilities/maxTools``;
    /// - ``ToolUse/chooseFirst`` needs at least one group;
    /// - ``ToolUse/required(toolNames:)`` is never sent with groups;
    /// - a provider that declares groups honours ``ToolUse/chooseFirst``.
    public var toolGroups: [ToolGroup]

    /// Creates a request.
    public init(
        turnID: UUID, messages: [ChatMessage], tools: [ToolDefinition] = [], modelID: String? = nil,
        webSearch: Bool = false, toolUse: ToolUse = .auto, toolGroups: [ToolGroup] = []
    ) {
        self.toolUse = toolUse
        self.toolGroups = toolGroups
        self.turnID = turnID
        self.messages = messages
        self.tools = tools
        self.modelID = modelID
        self.webSearch = webSearch
    }
}

/// How many tokens a response used, when the provider knows.
public struct Usage: Sendable, Hashable, Codable {
    /// Tokens in the request.
    public var inputTokens: Int?
    /// Tokens in the response.
    public var outputTokens: Int?

    /// Creates a usage record.
    public init(inputTokens: Int? = nil, outputTokens: Int? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }
}

/// One event of a streamed response.
///
/// A response is any number of `.text`, `.toolCall`, `.webSearch` and `.citation` events, in the order the model
/// produced them, then exactly one `.finished`.
public enum ChatEvent: Sendable, Hashable {
    /// A fragment of the answer. The concatenation of all fragments is the full text.
    case text(String)
    /// The model asks for a tool to run. A response may contain several.
    case toolCall(ToolCall)
    /// The model searched the web, inside the provider. What it read is untrusted content.
    ///
    /// Only a provider that declares ``ProviderCapabilities/supportsWebSearch`` emits it.
    case webSearch(WebSearchActivity)
    /// The answer cites a web page. Each page is reported once per response.
    ///
    /// Only a provider that declares ``ProviderCapabilities/supportsWebSearch`` emits it.
    case citation(WebCitation)
    /// The response is complete. No event follows it.
    case finished(Usage?)
}

/// What a web search inside a response is doing.
public enum WebSearchActivity: Sendable, Hashable {
    /// A search started. The model is reading results from the web.
    case started
    /// The search finished, with the query it ran, when the provider reports it.
    case finished(query: String?)
}

/// A web page an answer cites.
public struct WebCitation: Sendable, Hashable, Codable {
    /// The page's address, always `http` or `https`.
    public let url: URL
    /// The page's title, as the provider reported it, so untrusted.
    public let title: String

    /// Creates a citation, or returns `nil` when `url` isn't an `http` or `https` address.
    public init?(url: URL, title: String) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host() != nil
        else { return nil }
        self.url = url
        self.title = title
    }

    /// The address without its fragment, which is what makes two citations the same page.
    public var pageKey: String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.fragment = nil
        return parts.string ?? url.absoluteString
    }

    private enum CodingKeys: String, CodingKey { case url, title }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let url = try container.decode(URL.self, forKey: .url)
        guard let citation = Self(url: url, title: try container.decode(String.self, forKey: .title)) else {
            throw DecodingError.dataCorruptedError(
                forKey: .url, in: container, debugDescription: "A citation must be an http or https address.")
        }
        self = citation
    }
}
