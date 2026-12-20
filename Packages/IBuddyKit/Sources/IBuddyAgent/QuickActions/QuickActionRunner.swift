public import Foundation
public import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices

/// A tool that ran during a quick action, and how it went.
///
/// A tool the user declined has no outcome.
public struct ToolOutcome: Sendable, Hashable {
    /// The tool, by the id the Orchestrator knows it by.
    ///
    /// Match on this, never on an attachment's kind.
    public let toolID: ToolID
    /// What the tool does to the world.
    public let effect: ToolEffect
    /// The trust and data policy its result carried.
    public let policy: EffectivePolicy
    /// Whether it ran and failed: it was approved, and its result is an error.
    ///
    /// A confirmation nobody answered, or one the user dismissed, is not a failure: nothing ran.
    public let failed: Bool
    /// The cards it returned, when it succeeded.
    ///
    /// They may hold text that other people wrote. They reach Siri or Shortcuts only through a plugin's decoder,
    /// such as the Calendar plugin's `addedEvent(in:)`, never as they are.
    public let attachments: [IBuddyPluginSDK.Attachment]

    /// Creates an outcome.
    public init(
        toolID: ToolID, effect: ToolEffect, policy: EffectivePolicy, failed: Bool,
        attachments: [IBuddyPluginSDK.Attachment]
    ) {
        self.toolID = toolID
        self.effect = effect
        self.policy = policy
        self.failed = failed
        self.attachments = attachments
    }
}

/// What a quick action tells the user.
public struct QuickActionResult: Sendable, Hashable {
    /// How the user can carry on in the app.
    public enum Continuation: Sendable, Hashable {
        /// The turn ran out of time and goes on in the app.
        case handoff
        /// The turn needs a permission that only the app can ask for.
        case needsAccess(SystemPermission)
        /// Something only the app can fix, such as no model being available.
        case openApp
    }

    /// The conversation the exchange was saved in.
    ///
    /// It is a new, unsaved id if the conversation couldn't be created.
    public let conversationID: UUID
    /// What to say or show: the answer, or an explanation.
    public let message: String
    /// How to carry on in the app, if the turn needs that.
    public let continuation: Continuation?
    /// Whether the user stopped the turn, for example by dismissing Siri.
    public let wasStopped: Bool
    /// The tools that ran and weren't declined, in order.
    ///
    /// It is what actually happened. The answer in ``message`` is the model's words, which can claim something
    /// that never happened.
    public internal(set) var toolOutcomes: [ToolOutcome]
    /// What IBuddy itself says about carrying on in the app, without the model's answer, or `nil` when the turn
    /// doesn't continue there.
    ///
    /// ``message`` joins the answer to this line. An intent that reports what actually happened uses this line
    /// alone, because the answer can claim something that never happened.
    public let continuationLine: String?

    /// Creates a result.
    public init(
        conversationID: UUID, message: String, continuation: Continuation? = nil, wasStopped: Bool = false,
        toolOutcomes: [ToolOutcome] = [], continuationLine: String? = nil
    ) {
        self.conversationID = conversationID
        self.message = message
        self.continuation = continuation
        self.wasStopped = wasStopped
        self.toolOutcomes = toolOutcomes
        self.continuationLine = continuationLine
    }

    /// What Siri says: the answer without links, citations or web addresses, which it would read aloud.
    ///
    /// ``message`` keeps them, for Shortcuts.
    public var spokenMessage: String { SpokenAnswer.plain(message) }

    /// What Siri says for ``continuationLine``, without links, or `nil` when the turn doesn't continue.
    public var spokenContinuation: String? { continuationLine.map(SpokenAnswer.plain) }

    /// The link that opens the app for ``continuation``.
    public var continueURL: URL? {
        switch continuation {
        case nil: nil
        case .needsAccess(let permission): DeepLink.conversation(conversationID, needsAccess: permission).url
        case .handoff, .openApp: DeepLink.conversation(conversationID, needsAccess: nil).url
        }
    }
}

/// Answers a message for Siri, Shortcuts, Spotlight and the Action Button.
///
/// It runs a full agent turn in a new conversation in General, so the exchange is in the history like any
/// other. The turn has a short time budget. If it runs out, the rest goes on in the app.
public struct QuickActionRunner: Sendable {
    private let store: ConversationStore
    private let runner: any TurnRunner
    private let handoff: HandoffCoordinator?
    private let softDeadline: Duration
    private let permissionWait: Duration

    /// Creates a runner.
    ///
    /// - Parameters:
    ///   - store: Where the conversation is created.
    ///   - runner: Runs and saves the turn.
    ///   - handoff: Carries on a turn that runs out of time. Without it the turn simply stops.
    ///   - softDeadline: How long the turn may run before it is handed off.
    ///   - permissionWait: How long to wait for the user to answer a system permission prompt.
    public init(
        store: ConversationStore, runner: any TurnRunner, handoff: HandoffCoordinator?,
        softDeadline: Duration = .seconds(20), permissionWait: Duration = .seconds(10)
    ) {
        self.store = store
        self.runner = runner
        self.handoff = handoff
        self.softDeadline = softDeadline
        self.permissionWait = permissionWait
    }

    /// Answers `prompt`.
    ///
    /// Cancelling the task that calls this cancels the turn, and the exchange is saved as stopped.
    /// `confirmations` is how the system asks the user to approve a tool that changes something.
    ///
    /// - Parameters:
    ///   - prompt: What the user asked.
    ///   - confirmations: How the user is asked to approve a change.
    ///   - allowedTools: The only tools the turn may use, or `nil` for every tool. See
    ///     ``TurnInput/allowedTools``.
    /// - Returns: What the turn produced, saved in a new conversation.
    public func ask(
        _ prompt: String, confirmations: any ConfirmationPresenter, allowedTools: Set<ToolID>? = nil
    ) async -> QuickActionResult {
        let conversationID: UUID
        do {
            conversationID = try await store.createConversation().id
        } catch {
            return QuickActionResult(conversationID: UUID(), message: userMessage(for: error))
        }
        var tally = Tally()
        do {
            // The turn's task is created inside `run`, so it inherits the wait.
            let stream = PermissionPromptWait.$current.withValue(permissionWait) {
                runner.run(
                    TurnInput(
                        conversationID: conversationID, text: prompt, surface: .quickAction, deadline: softDeadline,
                        confirmations: confirmations, allowedTools: allowedTools))
            }
            for try await event in stream { tally.add(event) }
        } catch {
            return failure(error, in: conversationID)
        }
        var answer = await result(of: tally, in: conversationID)
        answer.toolOutcomes = tally.outcomes
        return answer
    }

    // MARK: Results

    /// What happened during the turn.
    private struct Tally {
        var text = ""
        var declined = false
        var access: SystemPermission?
        var outcome: TurnOutcome?
        var outcomes: [ToolOutcome] = []

        mutating func add(_ event: TurnEvent) {
            switch event {
            case .text(let fragment): text += fragment
            case .toolFinished(let run):
                if !run.wasDeclined, let toolID = run.toolID, let effect = run.effect {
                    outcomes.append(
                        ToolOutcome(
                            toolID: toolID, effect: effect, policy: run.policy,
                            failed: run.didRun && run.result.isError,
                            attachments: run.result.isError ? [] : run.attachments))
                }
                if run.wasDeclined { declined = true }
                if let permission = run.needsForegroundPermission { access = permission }
            case .finished(let outcome): self.outcome = outcome
            default: break
            }
        }
    }

    private func result(of tally: Tally, in conversationID: UUID) async -> QuickActionResult {
        let answer = tally.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch tally.outcome {
        case nil, .cancelled:
            return QuickActionResult(
                conversationID: conversationID, message: answer.isEmpty ? QuickActionText.stopped : answer,
                wasStopped: true)
        case .needsHandoff:
            await handoff?.handOff(conversationID)
            let message = answer.isEmpty ? QuickActionText.handoff : answer + "\n\n" + QuickActionText.handoff
            return QuickActionResult(
                conversationID: conversationID, message: message, continuation: .handoff,
                continuationLine: QuickActionText.handoff)
        case .providerStopped(let stop, _):
            // The conversation holds the stop, so opening IBuddy shows what to do. The intent never offers to
            // switch providers itself.
            // With something to choose, the request can be finished in the app. Otherwise something must be fixed.
            let next = stop.offer != nil ? QuickActionText.finishInApp : QuickActionText.openApp
            let lines = [answer, stop.message, next].filter { !$0.isEmpty }
            return QuickActionResult(
                conversationID: conversationID, message: lines.joined(separator: "\n\n"), continuation: .openApp,
                continuationLine: [stop.message, next].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        case .completed, .stepLimitReached:
            if let permission = tally.access {
                return QuickActionResult(
                    conversationID: conversationID, message: QuickActionText.needsAccess(to: permission.displayName),
                    continuation: .needsAccess(permission),
                    continuationLine: QuickActionText.needsAccess(to: permission.displayName))
            }
            let message =
                answer.isEmpty ? (tally.declined ? QuickActionText.declined : QuickActionText.noAnswer) : answer
            return QuickActionResult(conversationID: conversationID, message: message)
        }
    }

    private func failure(_ error: any Error, in conversationID: UUID) -> QuickActionResult {
        if error is CancellationError {
            return QuickActionResult(
                conversationID: conversationID, message: QuickActionText.stopped, wasStopped: true)
        }
        let message = userMessage(for: error)
        guard error is RoutingFailure else {
            return QuickActionResult(conversationID: conversationID, message: message)
        }
        return QuickActionResult(
            conversationID: conversationID, message: message + "\n\n" + QuickActionText.openApp,
            continuation: .openApp, continuationLine: message + "\n\n" + QuickActionText.openApp)
    }
}
