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

    /// Creates a tool result.
    public init(callID: String, name: String, content: String, isError: Bool = false) {
        self.callID = callID
        self.name = name
        self.content = content
        self.isError = isError
    }
}

/// Who wrote a ``ChatMessage``.
public enum ChatRole: String, Sendable, Hashable, Codable {
    case system, user, assistant, tool
}

/// A file or image the user attached to a message.
///
/// Only the type exists in this version. Ingestion arrives with the attachments milestone.
public struct InputAttachment: Sendable, Hashable, Codable, Identifiable {
    /// A unique id for the attachment.
    public let id: UUID
    /// The file name to show to the user.
    public let filename: String
    /// The uniform type identifier, for example `public.png`.
    public let typeIdentifier: String
    /// Where the copied file lives in the app group.
    public let fileURL: URL

    /// Creates an attachment description.
    public init(id: UUID = UUID(), filename: String, typeIdentifier: String, fileURL: URL) {
        self.id = id
        self.filename = filename
        self.typeIdentifier = typeIdentifier
        self.fileURL = fileURL
    }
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
        cloudAllowed: Bool = true,
        restrictedBy: String? = nil,
        containsUntrusted: Bool = false
    ) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolResult = toolResult
        self.attachments = attachments
        self.cloudAllowed = cloudAllowed
        self.restrictedBy = restrictedBy
        self.containsUntrusted = containsUntrusted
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

    /// Creates a request.
    public init(turnID: UUID, messages: [ChatMessage], tools: [ToolDefinition] = []) {
        self.turnID = turnID
        self.messages = messages
        self.tools = tools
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
/// A response is any number of `.text` and `.toolCall` events, then exactly one `.finished`.
public enum ChatEvent: Sendable, Hashable {
    /// A fragment of the answer. The concatenation of all fragments is the full text.
    case text(String)
    /// The model asks for a tool to run. A response may contain several.
    case toolCall(ToolCall)
    /// The response is complete. No event follows it.
    case finished(Usage?)
}
