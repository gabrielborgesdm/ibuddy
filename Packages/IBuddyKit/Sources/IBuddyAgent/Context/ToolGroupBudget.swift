internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK

/// What the tools of a request take in the model's context window (design decision 20).
///
/// A request with tool groups can carry more tools than the provider's `maxTools`, but only `maxTools` of the
/// grouped ones can be open at once. So the window holds the tools in no group, the largest `maxTools` grouped
/// definitions, and what the provider adds for the groups: its reply call and instruction line once, and for
/// each group its opener, name and description.
struct ToolGroupBudget {
    let definitions: [ToolDefinition]
    let groups: [ToolGroup]
    let capabilities: ProviderCapabilities
    /// The most definitions to count when there are no groups, or `nil` to count every one.
    ///
    /// Settings and the composer use it to size images before the router has chosen anything.
    var offerLimit: Int?

    init(
        definitions: [ToolDefinition], groups: [ToolGroup], capabilities: ProviderCapabilities,
        offerLimit: Int? = nil
    ) {
        self.definitions = definitions
        self.groups = groups
        self.capabilities = capabilities
        self.offerLimit = offerLimit
    }

    /// The definitions that count toward the window.
    func countedDefinitions(estimator: any TokenEstimator) -> [ToolDefinition] {
        let (open, closed) = split()
        let largestFirst = { (list: [ToolDefinition]) in
            list.map { (definition: $0, size: Self.size(of: $0, estimator: estimator)) }
                .sorted { $0.size > $1.size }.map(\.definition)
        }
        if groups.isEmpty {
            guard let offerLimit else { return definitions }
            return Array(largestFirst(definitions).prefix(max(offerLimit, 0)))
        }
        return open + Array(largestFirst(closed).prefix(max(capabilities.maxTools, 0)))
    }

    /// The tokens the provider adds for the groups, besides the tools.
    func overheadTokens(estimator _: any TokenEstimator) -> Int {
        guard !groups.isEmpty else { return 0 }
        let characters = groups.reduce(capabilities.toolGroupOverheadCharacters) {
            $0 + capabilities.openerOverheadCharacters + $1.name.count + $1.description.count
        }
        return (characters + 2) / 3
    }

    /// The tokens of the system message and tools when the largest tools there are are offered, so the result
    /// holds whatever the user types.
    func worstCaseFixedTokens(system: String, estimator: any TokenEstimator) -> Int {
        let tools = countedDefinitions(estimator: estimator).reduce(0) { $0 + Self.size(of: $1, estimator: estimator) }
        return 4 + estimator.estimateTokens(in: system) + tools + overheadTokens(estimator: estimator)
    }

    private func split() -> (open: [ToolDefinition], closed: [ToolDefinition]) {
        let grouped = Set(groups.flatMap(\.toolNames))
        return (definitions.filter { !grouped.contains($0.name) }, definitions.filter { grouped.contains($0.name) })
    }

    private static func size(of tool: ToolDefinition, estimator: any TokenEstimator) -> Int {
        4 + estimator.estimateTokens(in: ImageCapacity.json(tool))
    }
}

extension ToolGroup {
    /// One group per plugin among `tools`: the plugin's id, name and summary, and the model names of its tools,
    /// in registration order.
    static func groups(of tools: [CatalogTool]) -> [ToolGroup] {
        var order: [String] = []
        var byPlugin: [String: [CatalogTool]] = [:]
        for tool in tools {
            if byPlugin[tool.manifest.id] == nil { order.append(tool.manifest.id) }
            byPlugin[tool.manifest.id, default: []].append(tool)
        }
        return order.compactMap { id in
            guard let own = byPlugin[id], let manifest = own.first?.manifest else { return nil }
            return ToolGroup(
                id: id, name: manifest.name, description: manifest.summary, toolNames: own.map(\.modelName))
        }
    }
}
