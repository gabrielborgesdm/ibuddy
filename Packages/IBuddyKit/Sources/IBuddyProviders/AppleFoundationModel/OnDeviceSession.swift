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

    /// Creates a session that starts from `transcript` and may call `tools` through `toolHandler`.
    func makeSession(
        transcript: OnDeviceTranscript, tools: [ToolDefinition], toolHandler: @escaping OnDeviceToolHandler
    ) -> any OnDeviceSession
}

extension OnDeviceSessionFactory {
    /// A factory declares no vision unless it says so.
    public var supportsVision: Bool { false }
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
