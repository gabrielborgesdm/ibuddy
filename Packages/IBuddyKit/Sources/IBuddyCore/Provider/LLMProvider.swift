public import Foundation

/// A model provider: Apple's on-device model, a cloud API, or a local runtime.
///
/// The agent talks to every model through this contract. A turn with tools is several `stream` calls:
/// when the model emits ``ChatEvent/toolCall(_:)``, the agent runs the tool and calls `stream` again
/// with the result added to the history.
public protocol LLMProvider: Sendable {
    /// A stable identifier, for example `apple.foundation-model`.
    var id: ProviderID { get }
    /// The name shown to the user.
    var displayName: String { get }
    /// What the provider can do.
    var capabilities: ProviderCapabilities { get }
    /// What the provider can do with the model `id`, for a provider that serves several.
    ///
    /// `nil` means the provider's own default model. The default implementation returns ``capabilities``.
    func capabilities(forModel id: String?) -> ProviderCapabilities
    /// Counts tokens the way this provider's model does, as closely as it can be estimated.
    ///
    /// The default is a conservative estimate that errs on the side of too many tokens.
    var tokenEstimator: any TokenEstimator { get }

    /// Whether the provider can serve requests right now, and if not, why.
    func availability() async -> ProviderAvailability

    /// Streams the response to `request`.
    ///
    /// The stream ends with a single ``ChatEvent/finished(_:)``, or fails with a ``ProviderError``.
    /// Cancelling the consumer ends the stream promptly.
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error>

    /// Tells the provider a turn is over, whatever its outcome, so it can release per-turn state.
    func finishTurn(_ turnID: UUID) async
}

extension LLMProvider {
    /// The provider's ``capabilities``, whatever the model.
    public func capabilities(forModel _: String?) -> ProviderCapabilities { capabilities }

    /// A conservative estimate: about one token per three bytes.
    public var tokenEstimator: any TokenEstimator { ConservativeTokenEstimator() }

    /// Does nothing.
    ///
    /// Providers that keep per-turn state override it.
    public func finishTurn(_: UUID) async {}
}

/// Identifies a provider.
public struct ProviderID: Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    /// The identifier text.
    public let rawValue: String

    /// Creates an id from text.
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public init(stringLiteral value: String) { self.rawValue = value }

    public var description: String { rawValue }
}

extension ProviderID {
    /// The ChatGPT plan provider.
    public static let chatGPT: ProviderID = "openai.chatgpt"
    /// Apple's on-device model.
    public static let appleOnDevice: ProviderID = "apple.foundation-model"
}

/// What a provider can do.
///
/// The agent never asks for a feature the provider doesn't declare.
public struct ProviderCapabilities: Sendable, Hashable {
    /// Whether responses arrive progressively.
    public var supportsStreaming: Bool
    /// Whether the provider accepts tool definitions and emits tool calls.
    public var supportsToolCalling: Bool
    /// Whether the provider accepts images.
    public var supportsVision: Bool
    /// Whether the provider can search the web on its own, inside a response.
    ///
    /// When it can, the agent asks for it with ``ChatRequest/webSearch``, and the provider reports each search
    /// with ``ChatEvent/webSearch(_:)`` and each cited page with ``ChatEvent/citation(_:)``.
    public var supportsWebSearch: Bool
    /// Whether the model runs on the device, so restricted data may be sent to it.
    public var isOnDevice: Bool
    /// The context window, in tokens.
    public var contextWindowTokens: Int
    /// The model's knowledge cutoff, when known.
    public var knowledgeCutoff: Date?
    /// The most tools to offer in one request.
    public var maxTools: Int
    /// How many tokens one prepared image takes in the context window, as an estimate.
    ///
    /// Only meaningful when ``supportsVision`` is `true`.
    public var tokensPerImage: Int
    /// Whether a request can require the model's first response to be a call to one of its tools.
    ///
    /// The agent sets ``ChatRequest/toolUse`` to ``ToolUse/required(toolNames:)`` only for a provider that
    /// declares this. `false` by default.
    public var supportsForcedToolCalls: Bool
    /// Whether the provider keeps a request's ``ChatRequest/toolGroups`` closed until the model opens them,
    /// and honours ``ToolUse/chooseFirst``.
    ///
    /// A provider that doesn't declare it is offered every tool at once. `false` by default.
    public var supportsToolGroups: Bool
    /// How many characters the provider adds to the context for tool groups, besides the tools themselves:
    /// its reply call and its instruction line. 0 by default.
    public var toolGroupOverheadCharacters: Int
    /// How many characters the provider adds to the context for each group's opener, besides the group's name
    /// and description. 0 by default.
    public var openerOverheadCharacters: Int

    /// Creates a capability description.
    public init(
        supportsStreaming: Bool = true,
        supportsToolCalling: Bool = true,
        supportsVision: Bool = false,
        supportsWebSearch: Bool = false,
        isOnDevice: Bool,
        contextWindowTokens: Int,
        knowledgeCutoff: Date? = nil,
        maxTools: Int,
        tokensPerImage: Int = 1_000,
        supportsForcedToolCalls: Bool = false,
        supportsToolGroups: Bool = false,
        toolGroupOverheadCharacters: Int = 0,
        openerOverheadCharacters: Int = 0
    ) {
        self.supportsToolGroups = supportsToolGroups
        self.toolGroupOverheadCharacters = toolGroupOverheadCharacters
        self.openerOverheadCharacters = openerOverheadCharacters
        self.tokensPerImage = tokensPerImage
        self.supportsForcedToolCalls = supportsForcedToolCalls
        self.supportsStreaming = supportsStreaming
        self.supportsToolCalling = supportsToolCalling
        self.supportsVision = supportsVision
        self.supportsWebSearch = supportsWebSearch
        self.isOnDevice = isOnDevice
        self.contextWindowTokens = contextWindowTokens
        self.knowledgeCutoff = knowledgeCutoff
        self.maxTools = maxTools
    }
}

/// Why a provider can't serve requests.
public enum UnavailableReason: Sendable, Hashable, Codable, CaseIterable {
    /// The device can't run the model.
    case deviceNotEligible
    /// The user turned the feature off.
    case turnedOffByUser
    /// The model is still downloading or preparing.
    case modelNotReady
    /// The provider needs setup, such as an API key.
    case missingConfiguration
    /// The user isn't signed in to the provider's account, or the account's session ended.
    case signedOut
    /// The account's plan doesn't include the service.
    case planNotEligible
    /// The plan's usage limit is reached.
    case usageLimitReached
    /// The provider's service is down or can't be reached on its side.
    case serviceUnavailable
    /// The chosen model isn't offered to this account anymore.
    case modelNotOffered

    /// The Core String Catalog key of the user-facing explanation.
    public var userMessageKey: String {
        switch self {
        case .deviceNotEligible: "provider.unavailable.deviceNotEligible"
        case .turnedOffByUser: "provider.unavailable.turnedOff"
        case .modelNotReady: "provider.unavailable.modelNotReady"
        case .missingConfiguration: "provider.unavailable.missingConfiguration"
        case .signedOut: "provider.unavailable.signedOut"
        case .planNotEligible: "provider.unavailable.planNotEligible"
        case .usageLimitReached: "provider.unavailable.usageLimitReached"
        case .serviceUnavailable: "provider.unavailable.serviceUnavailable"
        case .modelNotOffered: "provider.unavailable.modelNotOffered"
        }
    }

    /// The explanation, localized.
    public var userMessage: String { localized(String.LocalizationValue(userMessageKey)) }

    /// A few words for a row or a subtitle, such as "Signed out", localized.
    public var shortMessage: String {
        switch self {
        case .deviceNotEligible: localized("provider.unavailable.short.deviceNotEligible")
        case .turnedOffByUser: localized("provider.unavailable.short.turnedOff")
        case .modelNotReady: localized("provider.unavailable.short.modelNotReady")
        case .missingConfiguration: localized("provider.unavailable.short.missingConfiguration")
        case .signedOut: localized("provider.unavailable.short.signedOut")
        case .planNotEligible: localized("provider.unavailable.short.planNotEligible")
        case .usageLimitReached: localized("provider.unavailable.short.usageLimitReached")
        case .serviceUnavailable: localized("provider.unavailable.short.serviceUnavailable")
        case .modelNotOffered: localized("provider.unavailable.short.modelNotOffered")
        }
    }
}

/// Whether a provider can serve requests right now.
public enum ProviderAvailability: Sendable, Hashable {
    case available
    case unavailable(UnavailableReason)

    /// Whether requests can be served.
    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

/// A failure of a provider, every one with a message the user can understand.
public enum ProviderError: Error, Sendable, Hashable {
    /// The provider can't serve requests.
    case unavailable(UnavailableReason)
    /// The provider is busy.
    case rateLimited
    /// The request is larger than the context window.
    case contextTooLong
    /// The consumer cancelled.
    case cancelled
    /// The provider couldn't be reached.
    case network
    /// The provider's safety filter declined the request, or the model refused it.
    ///
    /// Sending the same conversation again fails the same way.
    case declined
    /// Anything else.
    case unknown

    /// The Core String Catalog key of the user-facing message.
    public var userMessageKey: String {
        switch self {
        case .unavailable(let reason): reason.userMessageKey
        case .rateLimited: "provider.error.rateLimited"
        case .contextTooLong: "provider.error.contextTooLong"
        case .cancelled: "provider.error.cancelled"
        case .network: "provider.error.network"
        case .declined: "provider.error.declined"
        case .unknown: "provider.error.unknown"
        }
    }

    /// The message to show the user, localized.
    public var userMessage: String { localized(String.LocalizationValue(userMessageKey)) }
}
