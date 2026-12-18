public import IBuddyCore

/// Confirms a tool through the system's own confirmation UI, for turns that run from Siri or Shortcuts.
///
/// The intent supplies `ask`, which shows the system prompt and returns when the user approves. It throws
/// when they say no, which is how App Intents reports a refusal.
public struct IntentConfirmationPresenter: ConfirmationPresenter {
    private let ask: @Sendable (ConfirmationRequest) async throws -> Void

    /// Creates a presenter that asks with `ask`.
    public init(_ ask: @escaping @Sendable (ConfirmationRequest) async throws -> Void) {
        self.ask = ask
    }

    public func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer {
        do {
            try await ask(request)
            return .approve(alwaysAllow: false)
        } catch {
            // Siri going away cancels the task. That is "no answer" rather than "no".
            return Task.isCancelled ? .dismissed : .deny
        }
    }
}
