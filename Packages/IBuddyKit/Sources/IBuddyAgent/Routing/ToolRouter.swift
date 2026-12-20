public import IBuddyCore

/// What a router needs to decide which tools to offer.
///
/// It holds no text of the user's message: routing never reads what was typed, so a list of words can't come
/// back (design decision 20).
public struct ToolRoutingRequest: Sendable {
    /// The conversation before the current user message, including earlier tool calls.
    public var history: [ChatMessage]
    /// The most tools the provider can be offered, or can have open at once when it supports tool groups.
    public var maxTools: Int
    /// Whether the provider that will answer opens groups of tools on demand.
    public var supportsToolGroups: Bool
    /// The only tools the turn may use, or `nil` for every tool.
    ///
    /// See ``TurnInput/allowedTools``.
    public var allowedToolIDs: Set<ToolID>?

    /// Creates a request.
    public init(
        history: [ChatMessage] = [], maxTools: Int, supportsToolGroups: Bool = false,
        allowedToolIDs: Set<ToolID>? = nil
    ) {
        self.history = history
        self.maxTools = maxTools
        self.supportsToolGroups = supportsToolGroups
        self.allowedToolIDs = allowedToolIDs
    }
}

/// The tools to offer a request, how they are grouped, and whether the model must choose first.
public struct ToolSelection: Sendable {
    /// The tools to offer.
    ///
    /// For a provider without groups, most relevant first and at most ``ToolRoutingRequest/maxTools`` of them.
    /// With ``groups`` there can be more, since only `maxTools` of them are open at once.
    public var tools: [CatalogTool]
    /// The tools the model opens on demand, one group per plugin, when the provider supports it.
    ///
    /// A group is a set of tools the model can open, never a plugin: the provider reads only its name, its
    /// description and the names of its tools. Empty for a provider that doesn't support groups, and for a turn
    /// limited to some tools.
    public var groups: [ToolGroup]
    /// What the model must do first: ``ToolUse/chooseFirst`` with groups, ``ToolUse/required(toolNames:)`` when
    /// it must call one of the named tools, else `.auto`.
    ///
    /// It is what the router wants. The agent sends it only to a provider that can honour it.
    public var toolUse: ToolUse

    /// Creates a selection.
    public init(tools: [CatalogTool], groups: [ToolGroup] = [], toolUse: ToolUse = .auto) {
        self.tools = tools
        self.groups = groups
        self.toolUse = toolUse
    }
}

/// Decides which of the enabled plugins' tools are offered to the model for a request.
public protocol ToolRouter: Sendable {
    /// The tools to offer, how they are grouped, and what the model must do first.
    func select(from tools: [CatalogTool], for request: ToolRoutingRequest) async -> ToolSelection
}

/// Offers every tool, up to the provider's limit, and never requires a call.
///
/// For tests of things other than routing.
public struct OfferEverythingRouter: ToolRouter {
    /// Creates the router.
    public init() {}

    public func select(from tools: [CatalogTool], for request: ToolRoutingRequest) async -> ToolSelection {
        ToolSelection(tools: Array(tools.prefix(max(0, request.maxTools))))
    }
}
