public import Foundation
public import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices

/// Everything the agent needs to run one turn.
public struct TurnRequest: Sendable {
    /// Identifies the turn to the provider, which may keep per-turn state under it.
    public var turnID: UUID
    /// The conversation so far, ending with the user's message.
    public var messages: [ChatMessage]
    /// The date, locale and surface the turn runs in.
    public var context: ToolContext
    /// The most tool calls the turn may request.
    ///
    /// Every requested call counts.
    public var stepLimit: Int
    /// How long the turn may run before it is handed off.
    ///
    /// Time spent waiting for the user doesn't count.
    public var deadline: Duration?
    /// Who asks the user to confirm tools in this turn, instead of the orchestrator's own presenter.
    ///
    /// A quick action sets this to the system's confirmation UI, so it never reaches the app's sheet.
    public var confirmations: (any ConfirmationPresenter)?
    /// The provider that answers this turn, whatever the routing settings say.
    ///
    /// Set when the user continues a stopped turn with the provider it offered, or with the same one again. It
    /// bypasses routing for this turn only. The data rules still apply, so a cloud provider is never used for
    /// content that can't leave the device.
    public var provider: ProviderID?
    /// Whether the conversation stays on the device, so it is routed like "on-device only".
    public var staysOnDevice: Bool
    /// The provider the conversation uses, which replaces the user's default for this turn.
    public var conversationProviderID: ProviderID?
    /// The model to ask each provider for, by provider, when the conversation saved one.
    ///
    /// A provider that isn't listed uses its own default model.
    public var modelIDs: [ProviderID: String]
    /// The only tools the turn may use, or `nil` for every tool.
    ///
    /// See ``TurnInput/allowedTools``.
    public var allowedTools: Set<ToolID>?

    /// Creates a request.
    public init(
        turnID: UUID = UUID(), messages: [ChatMessage], context: ToolContext = ToolContext(), stepLimit: Int = 8,
        deadline: Duration? = nil, confirmations: (any ConfirmationPresenter)? = nil, provider: ProviderID? = nil,
        staysOnDevice: Bool = false, conversationProviderID: ProviderID? = nil, modelIDs: [ProviderID: String] = [:],
        allowedTools: Set<ToolID>? = nil
    ) {
        self.allowedTools = allowedTools
        self.conversationProviderID = conversationProviderID
        self.modelIDs = modelIDs
        self.provider = provider
        self.staysOnDevice = staysOnDevice
        self.turnID = turnID
        self.messages = messages
        self.context = context
        self.stepLimit = stepLimit
        self.deadline = deadline
        self.confirmations = confirmations
    }
}

/// A tool call that has finished, for the caller to show and record.
public struct ToolRun: Sendable {
    /// The call the model made, with the name it used.
    public let call: ToolCall
    /// The tool's stable id, or `nil` if the model asked for a tool that doesn't exist.
    public let toolID: ToolID?
    /// What the model is told.
    public let result: ToolResultPayload
    /// Result cards for the user.
    public let attachments: [IBuddyPluginSDK.Attachment]
    /// Buttons for the user, such as "Open Settings".
    public let actions: [ToolAction]
    /// The trust and data policy this result carries, the strictest of the plugin, the tool and the result.
    public let policy: EffectivePolicy
    /// The permission the tool needs but can only ask for in the app, if any.
    public let needsForegroundPermission: SystemPermission?
    /// Whether the user declined to let the tool run.
    public let wasDeclined: Bool
    /// What the tool does to the world, or `nil` if the model asked for a tool that doesn't exist.
    public let effect: ToolEffect?
    /// Whether the tool's `run` was called: the call was valid and, if it needed one, approved.
    ///
    /// It is `false` for an unknown tool, bad arguments, a declined confirmation and one nobody answered.
    public let didRun: Bool

    /// Creates a record of a tool run.
    public init(
        call: ToolCall, toolID: ToolID?, result: ToolResultPayload, attachments: [IBuddyPluginSDK.Attachment],
        actions: [ToolAction], policy: EffectivePolicy, needsForegroundPermission: SystemPermission? = nil,
        wasDeclined: Bool = false, effect: ToolEffect? = nil, didRun: Bool = false
    ) {
        self.didRun = didRun
        self.effect = effect
        self.needsForegroundPermission = needsForegroundPermission
        self.wasDeclined = wasDeclined
        self.call = call
        self.toolID = toolID
        self.result = result
        self.attachments = attachments
        self.actions = actions
        self.policy = policy
    }
}

/// Something that happened during a turn, in order.
public enum TurnEvent: Sendable {
    /// A fragment of the answer.
    case text(String)
    /// A tool is about to run, or be confirmed.
    case toolStarted(ToolCall, ToolID?)
    /// What the chat says about the tool that just started, such as "Checking Reminders…", or "Searching the
    /// web…" while the model searches.
    case toolStatus(String)
    /// The status ended without a tool finishing: a web search ended with nothing after it in the response.
    case toolStatusEnded
    /// The answer cites a web page. Sent once per page per response, so a turn may repeat a page across
    /// responses: consumers keep the first of each `WebCitation/pageKey`.
    case citation(WebCitation)
    /// A tool result links to a note or file of a connected source, with an id issued for this turn.
    ///
    /// Each one is reported once per turn.
    case noteCitation(NoteCitation)
    /// A search of the user's notes matched words only, for this reason. Sent each time a search does.
    case searchedByWordsOnly(WordsOnlyReason)
    /// A tool finished, failed, or was declined.
    case toolFinished(ToolRun)
    /// The user is being asked to confirm a tool.
    case confirmationNeeded(ConfirmationRequest)
    /// The rest of the turn moved to another provider.
    case providerChanged(ProviderID)
    /// Restricted content moved the turn on-device by itself, so the conversation should stay there.
    case conversationStaysOnDevice
    /// The model that is answering, once it is known.
    ///
    /// Sent after ``providerChanged(_:)`` by the runner that saves the turn, which knows the model's name.
    case answeringModel(ModelChoice)
    /// Attached text didn't fit the model's window, so part of it was left out.
    case attachmentsTruncated(TruncationNotice)
    /// What the turn has received so far became stricter: untrusted content came in, or something may no
    /// longer leave the device.
    ///
    /// Also sent when the turn starts, if its history or context already carry a restriction.
    case policyChanged(EffectivePolicy)
    /// The turn is over.
    case finished(TurnOutcome)
}

/// How a turn ended.
public enum TurnOutcome: Sendable {
    /// The model answered.
    case completed
    /// The model asked for more tool calls than allowed. The partial answer stands.
    case stepLimitReached
    /// The caller cancelled.
    case cancelled
    /// Time ran out. Resume with the checkpoint.
    case needsHandoff(TurnCheckpoint)
    /// The provider couldn't serve the turn, so it stopped and nothing else was asked.
    ///
    /// The checkpoint holds the history so far, with the completed tool calls and any streamed text. Continue
    /// from it with the offered provider, or with the same one once it is fixed.
    case providerStopped(ProviderStop, TurnCheckpoint)
}

/// The conversation as it stood when a turn was handed off.
///
/// It holds every tool call that completed and its result, so resuming never runs a tool twice.
public struct TurnCheckpoint: Sendable, Hashable {
    /// The messages to continue from.
    public let messages: [ChatMessage]

    /// Creates a checkpoint.
    public init(messages: [ChatMessage]) { self.messages = messages }
}
