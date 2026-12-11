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
}

/// Creates sessions for the on-device model.
///
/// The real one wraps Foundation Models; tests use a scripted one.
public protocol OnDeviceSessionFactory: Sendable {
    /// Creates a session that follows `instructions` and may call `tools` through `toolHandler`.
    func makeSession(
        instructions: String, tools: [ToolDefinition], toolHandler: @escaping OnDeviceToolHandler
    ) -> any OnDeviceSession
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
