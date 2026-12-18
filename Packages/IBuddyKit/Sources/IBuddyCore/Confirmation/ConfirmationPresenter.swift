/// What the user is asked to approve.
public struct ConfirmationRequest: Sendable, Hashable {
    /// The tool that wants to run.
    public let toolID: ToolID
    /// A plain-language description of the action, including its key arguments.
    public let summary: String
    /// Whether the user may choose "always allow" for this tool.
    public let allowsAlwaysAllow: Bool

    /// Creates a confirmation request.
    public init(toolID: ToolID, summary: String, allowsAlwaysAllow: Bool) {
        self.toolID = toolID
        self.summary = summary
        self.allowsAlwaysAllow = allowsAlwaysAllow
    }
}

/// The user's answer to a ``ConfirmationRequest``.
public enum ConfirmationAnswer: Sendable, Hashable {
    /// Run the tool. `alwaysAllow` remembers the choice for next time.
    case approve(alwaysAllow: Bool)
    /// Don't run the tool.
    case deny
    /// The confirmation went away without an answer. The tool doesn't run.
    case dismissed
}

/// Asks the user to approve a side effect, in whatever surface owns the turn.
///
/// The app shows a sheet, and intents use the system's confirmation UI. The agent only knows this port.
public protocol ConfirmationPresenter: Sendable {
    /// Shows `request` and returns the user's answer.
    func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer
}
