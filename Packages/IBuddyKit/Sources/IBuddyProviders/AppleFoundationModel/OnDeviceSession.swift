public import IBuddyCore

/// Runs a tool the model asked for and returns the text the model should read.
///
/// The on-device model calls this in the middle of generating. The provider doesn't run the tool: it hands the
/// request to the agent and suspends here until the agent's follow-up request carries the result.
public typealias OnDeviceToolHandler = @Sendable (_ name: String, _ arguments: JSONValue) async throws -> String

/// One model session.
///
/// It owns the conversation state of a single turn.
public protocol OnDeviceSession: Sendable {
    /// Streams the model's answer to `prompt`.
    ///
    /// Each element is the answer so far (cumulative), not a fragment.
    func respond(to prompt: String) -> AsyncThrowingStream<String, any Error>

    /// Streams the model's answer to `prompt` and the `images` that came with it.
    ///
    /// The default ignores the images. A session for a model that can read images overrides it.
    func respond(to prompt: String, images: [ImageInput]) -> AsyncThrowingStream<String, any Error>
}

extension OnDeviceSession {
    public func respond(to prompt: String, images _: [ImageInput]) -> AsyncThrowingStream<String, any Error> {
        respond(to: prompt)
    }
}

/// What a new session is told before it answers: the instructions, and the conversation so far with who said
/// each part.
///
/// The conversation is kept as separate entries, not as text, because the model can't reliably tell who said
/// what in a transcript written out as text, and text in the instructions is trusted more than anything else.
public struct OnDeviceTranscript: Sendable, Equatable {
    /// One part of the conversation so far.
    public enum Entry: Sendable, Equatable {
        /// Something the user said.
        case prompt(String)
        /// Something the user said with images.
        case imagePrompt(String, [ImageInput])
        /// Something the model said.
        case response(String)
        /// Tools the model asked for.
        case toolCalls([ToolCall])
        /// What a tool returned.
        case toolOutput(callID: String, name: String, content: String)
    }

    /// What the model is told to do.
    ///
    /// Only system messages go here.
    public var instructions: String
    /// The conversation so far, oldest first.
    ///
    /// It doesn't include the prompt being answered.
    public var entries: [Entry]

    /// Creates a transcript.
    public init(instructions: String, entries: [Entry] = []) {
        self.instructions = instructions
        self.entries = entries
    }
}

/// Creates sessions for the on-device model.
///
/// The real one wraps Foundation Models; tests use a scripted one.
public protocol OnDeviceSessionFactory: Sendable {
    /// Whether the system model can read images, as it reports now.
    var supportsVision: Bool { get }

    /// The context size the system model reports now, in tokens.
    var contextSize: Int { get }

    /// Creates a session that starts from `transcript` and may call the tools of `setup` through `toolHandler`.
    ///
    /// - With ``ToolUse/required(toolNames:)`` the session's first response after the prompt must be a call to
    ///   one of the named tools. After a call, the model may answer or call any of the tools, in the same
    ///   response.
    /// - With groups and ``ToolUse/chooseFirst`` the first response must open a group, call the tool of an open
    ///   group, or reply without tools. Opening and replying are the session's own calls: they never reach
    ///   `toolHandler`.
    func makeSession(
        transcript: OnDeviceTranscript, setup: OnDeviceToolSetup, toolHandler: @escaping OnDeviceToolHandler
    ) -> any OnDeviceSession
}

extension OnDeviceSessionFactory {
    /// A factory declares no vision unless it says so.
    public var supportsVision: Bool { false }

    /// A factory reports the smallest size the provider ever assumes unless it says so.
    public var contextSize: Int { OnDeviceContext.floorTokens }
}

/// What the provider assumes about the on-device model's context.
public enum OnDeviceContext {
    /// The least context the provider assumes, in tokens.
    ///
    /// The provider is built at launch, possibly while Apple Intelligence is off, so what the model reports isn't
    /// always available.
    public static let floorTokens = 4_096
}

/// Whether the system model can be used, as the system reports it.
public enum OnDeviceAvailability: Sendable, Hashable {
    case available
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
}

/// Reports the system model's availability.
///
/// Injected so the mapping is testable.
public protocol OnDeviceAvailabilitySource: Sendable {
    /// The current availability.
    func current() async -> OnDeviceAvailability
}
