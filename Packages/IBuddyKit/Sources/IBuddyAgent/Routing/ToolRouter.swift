public import IBuddyCore

/// What a router needs to decide which tools to offer.
public struct ToolRoutingRequest: Sendable {
    /// The user's current message.
    public var text: String
    /// The conversation so far, including earlier tool calls.
    public var history: [ChatMessage]
    /// The most tools the provider can be offered.
    public var maxTools: Int

    /// Creates a request.
    public init(text: String, history: [ChatMessage] = [], maxTools: Int) {
        self.text = text
        self.history = history
        self.maxTools = maxTools
    }
}

/// Decides which of the enabled plugins' tools are offered to the model for a request.
public protocol ToolRouter: Sendable {
    /// The tools to offer, most relevant first, at most `request.maxTools` of them.
    func select(from tools: [CatalogTool], for request: ToolRoutingRequest) -> [CatalogTool]
}

/// Offers every tool, up to the provider's limit.
///
/// For tests of things other than routing.
public struct OfferEverythingRouter: ToolRouter {
    /// Creates the router.
    public init() {}

    public func select(from tools: [CatalogTool], for request: ToolRoutingRequest) -> [CatalogTool] {
        Array(tools.prefix(max(0, request.maxTools)))
    }
}
