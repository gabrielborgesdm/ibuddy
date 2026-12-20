internal import Foundation
public import IBuddyCore
internal import IBuddyPluginSDK

/// Decides which plugins' tools a model is offered, without reading the user's message (design decision 20).
///
/// The model that answers chooses the plugins it needs, so there is no model call here, no clock and no list of
/// words:
/// - A provider that opens tool groups on demand gets every enabled plugin's tools, one ``ToolGroup`` per
///   plugin, and ``ToolUse/chooseFirst``.
/// - Any other provider gets every tool while they fit in its limit. When they don't, plugins used in the last
///   few turns come first, then registration order, whole plugins only, and the log records it.
/// - A turn limited to some tools is offered exactly those tools and required to call one.
/// - With no plugin enabled there are no tools and no groups.
public struct PluginToolRouter: ToolRouter {
    private let recentTurns: Int
    private let log: any LogSink

    /// Creates a router.
    ///
    /// - Parameters:
    ///   - recentTurns: How many earlier turns keep a plugin first when the tools don't all fit.
    ///   - log: Where a trimmed offer is reported, with nothing of the message.
    public init(recentTurns: Int = 3, log: any LogSink = DiscardingLogSink()) {
        self.recentTurns = recentTurns
        self.log = log
    }

    public func select(from tools: [CatalogTool], for request: ToolRoutingRequest) async -> ToolSelection {
        guard request.maxTools > 0, !tools.isEmpty else { return ToolSelection(tools: []) }
        if request.allowedToolIDs != nil {
            let offered = Array(tools.prefix(request.maxTools))
            let toolUse: ToolUse = offered.isEmpty ? .auto : .required(toolNames: offered.map(\.modelName))
            return ToolSelection(tools: offered, toolUse: toolUse)
        }
        let plugins = Plugins(tools)
        if request.supportsToolGroups {
            return ToolSelection(tools: tools, groups: ToolGroup.groups(of: tools), toolUse: .chooseFirst)
        }
        if tools.count <= request.maxTools { return ToolSelection(tools: tools) }
        let recent = recentlyUsed(in: request.history, among: plugins)
        let offered = plugins.offer(recent + plugins.ids, upTo: request.maxTools)
        log.logPublic(
            .info,
            "Tool routing offered \(offered.count) of \(tools.count) tools: plugins used recently first, then registration order"
        )
        return ToolSelection(tools: offered)
    }

    /// The plugins whose tools were called in the last `recentTurns` turns of `history`, in registration order.
    private func recentlyUsed(in history: [ChatMessage], among plugins: Plugins) -> [String] {
        let starts = history.indices.filter { history[$0].role == .user }
        guard let first = starts.suffix(recentTurns).first else { return [] }
        let owners = plugins.ownerByModelName
        let used = Set(history[first...].flatMap(\.toolCalls).compactMap { owners[$0.name] })
        return plugins.ids.filter(used.contains)
    }
}

/// The enabled plugins that have tools, in registration order.
private struct Plugins {
    let ids: [String]
    private let byID: [String: [CatalogTool]]

    init(_ tools: [CatalogTool]) {
        var order: [String] = []
        var grouped: [String: [CatalogTool]] = [:]
        for tool in tools {
            let id = tool.manifest.id
            if grouped[id] == nil { order.append(id) }
            grouped[id, default: []].append(tool)
        }
        self.ids = order
        self.byID = grouped
    }

    var ownerByModelName: [String: String] {
        Dictionary(
            byID.flatMap { id, tools in tools.map { ($0.modelName, id) } }, uniquingKeysWith: { first, _ in first })
    }

    func tools(of id: String) -> [CatalogTool] { byID[id] ?? [] }

    /// The tools of the plugins in `order`, each plugin whole and only once, up to `limit` tools.
    ///
    /// A plugin whose tools don't all fit in the room left is skipped, not split.
    func offer(_ order: [String], upTo limit: Int) -> [CatalogTool] {
        var seen: Set<String> = []
        var offered: [CatalogTool] = []
        for id in order where ids.contains(id) && seen.insert(id).inserted {
            let own = tools(of: id)
            if offered.count + own.count <= limit { offered.append(contentsOf: own) }
        }
        return offered
    }
}
