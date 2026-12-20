public import Foundation
public import IBuddyCore
public import IBuddyPluginSDK

/// What the user asked, and where.
public struct TurnInput: Sendable {
    /// The conversation the message belongs to.
    public var conversationID: UUID
    /// The user's message.
    public var text: String
    /// The files attached to the message.
    public var attachments: [InputAttachment]
    /// The surface the message came from.
    public var surface: Surface
    /// How long the turn may run before it is handed off.
    public var deadline: Duration?
    /// The most tool calls the turn may request.
    public var stepLimit: Int
    /// Who confirms tools in this turn, instead of the app's own presenter.
    public var confirmations: (any ConfirmationPresenter)?
    /// The only tools the turn may use, or `nil` for every tool.
    ///
    /// When it is set, the model is offered only these tools, a call to any other gets "There is no tool named",
    /// and the provider is asked for no web search. A quick action whose text may have come from an automation
    /// sets it to the one thing the action is for.
    public var allowedTools: Set<ToolID>?

    /// Creates an input.
    public init(
        conversationID: UUID, text: String, attachments: [InputAttachment] = [], surface: Surface = .app,
        deadline: Duration? = nil, stepLimit: Int = 8, confirmations: (any ConfirmationPresenter)? = nil,
        allowedTools: Set<ToolID>? = nil
    ) {
        self.allowedTools = allowedTools
        self.attachments = attachments
        self.confirmations = confirmations
        self.conversationID = conversationID
        self.text = text
        self.surface = surface
        self.deadline = deadline
        self.stepLimit = stepLimit
    }
}

/// What the app, Siri, the Action Button and Shortcuts call to answer a message.
///
/// Every surface goes through this, so every turn is saved in its conversation the same way.
public protocol TurnRunner: Sendable {
    /// Saves the user's message with its attachments, answers it, and reports what happens.
    ///
    /// The stream fails with `TurnError.conversationBusy` if the conversation already has a running turn.
    func run(_ input: TurnInput) -> AsyncThrowingStream<TurnEvent, any Error>

    /// Continues a turn that ended with "needs handoff", or that a provider stopped, from what was saved.
    ///
    /// `confirmations` replaces the app's own presenter for this turn, when it isn't `nil`.
    ///
    /// With a `provider`, the turn is a stopped one: it is answered with that provider, whatever the routing
    /// settings say, but never over data that can't leave the device. The same message is answered, and no
    /// tool that already ran runs again. The stream fails with `TurnError.nothingToResume` when the stop was
    /// already answered or the user has moved on.
    func resume(
        _ conversationID: UUID, surface: Surface, deadline: Duration?, confirmations: (any ConfirmationPresenter)?,
        provider: ProviderID?
    ) -> AsyncThrowingStream<TurnEvent, any Error>
}

extension TurnRunner {
    /// Continues a turn that ended with "needs handoff", confirming with the app's own presenter.
    public func resume(
        _ conversationID: UUID, surface: Surface, deadline: Duration?
    ) -> AsyncThrowingStream<TurnEvent, any Error> {
        resume(conversationID, surface: surface, deadline: deadline, confirmations: nil, provider: nil)
    }

    /// Continues a turn that ended with "needs handoff", with `confirmations` instead of the app's presenter.
    public func resume(
        _ conversationID: UUID, surface: Surface, deadline: Duration?, confirmations: (any ConfirmationPresenter)?
    ) -> AsyncThrowingStream<TurnEvent, any Error> {
        resume(conversationID, surface: surface, deadline: deadline, confirmations: confirmations, provider: nil)
    }
}
