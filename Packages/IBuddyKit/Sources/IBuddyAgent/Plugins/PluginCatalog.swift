public import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices
internal import Synchronization

/// Why a plugin runs with fewer features than it declares.
public enum DegradedReason: Sendable, Hashable {
    /// A service the plugin requires has no provider at all.
    case missingService(ServiceKey)
    /// A service the plugin requires is provided only by a plugin that is turned off.
    case providerDisabled(ServiceKey, provider: String)
    /// The plugin is part of a loop of plugins that require each other.
    case dependencyCycle

    /// A short description for developers.
    ///
    /// Settings shows its own localized wording.
    public var text: String {
        switch self {
        case .missingService(let key): "missing service \(key.name)"
        case .providerDisabled(let key, let provider): "service \(key.name) needs \(provider), which is turned off"
        case .dependencyCycle: "dependency cycle"
        }
    }
}

/// Where a plugin stands.
public enum PluginState: Sendable, Hashable {
    /// Loaded, and everything it requires is available.
    case active
    /// Loaded, but features that need a missing service are unavailable.
    case degraded([DegradedReason])
    /// Turned off by the user. Its data is kept.
    case disabled
    /// Built for an SDK version this app doesn't accept. It isn't loaded.
    case incompatible(targets: SemanticVersion)
}

/// A plugin as Settings lists it.
public struct PluginEntry: Sendable, Hashable {
    /// What the plugin declares about itself.
    public let manifest: PluginManifest
    /// Where it stands now.
    public let state: PluginState
}

/// A plugin that was not loaded, with the reason for developers.
public enum CatalogProblem: Error, Sendable, Hashable {
    /// Two plugins declared the same id. The second isn't loaded.
    case duplicatePluginID(String, first: String, second: String)
    /// The manifest failed validation.
    case invalidManifest(plugin: String, ManifestError)
}

/// A tool as the agent sees it.
public struct CatalogTool: Sendable {
    /// The stable id, used for preferences and logs.
    public let toolID: ToolID
    /// The name the model sees.
    ///
    /// It's the plain tool name unless two plugins collide.
    public let modelName: String
    /// The tool itself.
    public let tool: any AssistantTool
    /// The manifest of the plugin that owns it.
    public let manifest: PluginManifest
}

/// Resolves services lazily, so enabling or disabling a plugin takes effect without a restart.
public final class ServiceRegistry: ServiceResolving {
    private struct Wiring: Sendable {
        let providers: [ServiceKey: [(id: String, plugin: any IBuddyPlugin)]]
        let isEnabled: @Sendable (String) -> Bool
    }

    private let wiring = Mutex<Wiring?>(nil)

    init() {}

    fileprivate func wire(
        providers: [ServiceKey: [(id: String, plugin: any IBuddyPlugin)]],
        isEnabled: @escaping @Sendable (String) -> Bool
    ) {
        wiring.withLock { $0 = Wiring(providers: providers, isEnabled: isEnabled) }
    }

    public func resolve(_ key: ServiceKey) -> (any PluginService)? {
        guard let wiring = wiring.withLock({ $0 }) else { return nil }
        for candidate in wiring.providers[key] ?? [] where wiring.isEnabled(candidate.id) {
            if let service = candidate.plugin.service(for: key) { return service }
        }
        return nil
    }
}

/// Every registered plugin, its state, and the tools it offers.
///
/// States and tools are computed on each call from the current enablement, so a plugin turned off in
/// Settings stops being offered from the next turn.
public final class PluginCatalog: Sendable {
    /// Plugins that were not loaded, and why.
    public let problems: [CatalogProblem]
    /// Resolves the services plugins require from each other.
    public let registry: ServiceRegistry

    private struct Loaded: Sendable {
        let manifest: PluginManifest
        /// `nil` when the plugin is incompatible and so isn't created.
        let plugin: (any IBuddyPlugin)?
    }

    private let loaded: [Loaded]
    private let isEnabled: @Sendable (String) -> Bool
    private let log: any LogSink
    /// The `plugin/tool` pairs whose reserved name was already reported.
    private let reported = Mutex<Set<String>>([])

    /// Loads `registrations`.
    ///
    /// - Parameters:
    ///   - registrations: The plugins to load.
    ///   - appSDK: The SDK version the app offers.
    ///   - isEnabled: Whether the user has the plugin turned on. Asked again on every use.
    ///   - log: Where a tool with a reserved name is reported, once per plugin and tool.
    ///   - makeContext: Builds the context a plugin is created with.
    public init(
        registrations: [PluginRegistration], appSDK: SemanticVersion = .sdk,
        isEnabled: @escaping @Sendable (String) -> Bool = { _ in true },
        log: any LogSink = DiscardingLogSink(),
        makeContext: @Sendable (PluginManifest, any ServiceResolving) -> any PluginContext
    ) {
        let registry = ServiceRegistry()
        var problems: [CatalogProblem] = []
        var loaded: [Loaded] = []
        var names: [String: String] = [:]
        for registration in registrations {
            let manifest = registration.manifest
            if let first = names[manifest.id] {
                problems.append(.duplicatePluginID(manifest.id, first: first, second: manifest.name))
                continue
            }
            do {
                try manifest.validate()
            } catch let error as ManifestError {
                problems.append(.invalidManifest(plugin: manifest.id, error))
                continue
            } catch {
                continue
            }
            names[manifest.id] = manifest.name
            let compatible = appSDK.accepts(pluginTargeting: manifest.sdkVersion)
            let plugin = compatible ? registration.make(makeContext(manifest, registry)) : nil
            loaded.append(Loaded(manifest: manifest, plugin: plugin))
        }
        var providers: [ServiceKey: [(id: String, plugin: any IBuddyPlugin)]] = [:]
        for entry in loaded {
            guard let plugin = entry.plugin else { continue }
            for key in entry.manifest.provides { providers[key, default: []].append((entry.manifest.id, plugin)) }
        }
        registry.wire(providers: providers, isEnabled: isEnabled)
        self.problems = problems
        self.registry = registry
        self.loaded = loaded
        self.isEnabled = isEnabled
        self.log = log
    }

    /// Every loaded plugin with its current state, in registration order.
    public var entries: [PluginEntry] {
        let states = computeStates()
        return loaded.map { PluginEntry(manifest: $0.manifest, state: states[$0.manifest.id] ?? .active) }
    }

    /// The current state of one plugin.
    public func state(of pluginID: String) -> PluginState? {
        computeStates()[pluginID]
    }

    /// The tools of every enabled plugin, with the names the model sees.
    ///
    /// A tool whose model name is reserved (`ToolGroup/isReservedToolName(_:)`) is left out, and a
    /// developer-facing error naming the plugin and the tool is logged once.
    public func tools() async -> [CatalogTool] {
        let states = computeStates()
        var collected: [(manifest: PluginManifest, tool: any AssistantTool)] = []
        for entry in loaded {
            guard let plugin = entry.plugin, isOffering(states[entry.manifest.id]) else { continue }
            for tool in await plugin.tools() {
                if ToolGroup.isReservedToolName(tool.name) {
                    reportReserved(plugin: entry.manifest.id, tool: tool.name)
                } else {
                    collected.append((entry.manifest, tool))
                }
            }
        }
        let counts = Dictionary(grouping: collected, by: { $0.tool.name }).mapValues(\.count)
        return collected.compactMap { manifest, tool in
            let collides = (counts[tool.name] ?? 0) > 1
            let modelName = collides ? Self.renamed(tool.name, in: manifest.id) : tool.name
            guard !ToolGroup.isReservedToolName(modelName) else {
                reportReserved(plugin: manifest.id, tool: modelName)
                return nil
            }
            return CatalogTool(
                toolID: ToolID(pluginID: manifest.id, toolName: tool.name), modelName: modelName, tool: tool,
                manifest: manifest)
        }
    }

    private func reportReserved(plugin: String, tool: String) {
        let first = reported.withLock { $0.insert(plugin + "/" + tool).inserted }
        guard first else { return }
        log.logPublic(
            .error,
            "Plugin \(plugin) has a tool named \(tool), which is reserved for the assistant's own calls (reply, open_…). It is left out."
        )
    }

    /// The name of a tool that collides with another plugin's, which never starts with `open_`.
    private static func renamed(_ tool: String, in pluginID: String) -> String {
        let name = modelSafe(pluginID) + "_" + tool
        return ToolGroup.isReservedToolName(name) ? "plugin_" + name : name
    }

    /// The renderers of every loaded plugin.
    ///
    /// Turned-off plugins are included, so a card from an earlier answer still draws after its plugin is
    /// disabled.
    public func renderers() -> [any ResultRenderer] {
        loaded.flatMap { $0.plugin?.renderers() ?? [] }
    }

    /// The renderers of every loaded plugin, with the id of the plugin each belongs to.
    public func renderersByPlugin() -> [(pluginID: String, renderers: [any ResultRenderer])] {
        loaded.map { (pluginID: $0.manifest.id, renderers: $0.plugin?.renderers() ?? []) }
    }

    /// How each loaded plugin connects the sources the user chooses, such as a notes folder.
    ///
    /// Turned-off plugins are included, so a source can still be disconnected.
    public func sourceConnectors() -> [any SourceConnector] {
        loaded.flatMap { $0.plugin?.sourceConnectors() ?? [] }
    }

    /// What opens the notes and files each loaded plugin's answers cite.
    public func sourcePreviewers() -> [any SourcePreviewer] {
        loaded.flatMap { $0.plugin?.sourcePreviewers() ?? [] }
    }

    /// The context providers of every enabled plugin, with the manifest that says what data they may share.
    func contextProviders() -> [(manifest: PluginManifest, provider: any ContextProvider)] {
        let states = computeStates()
        return loaded.flatMap { entry -> [(manifest: PluginManifest, provider: any ContextProvider)] in
            guard let plugin = entry.plugin, isOffering(states[entry.manifest.id]) else { return [] }
            return plugin.contextProviders().map { (entry.manifest, $0) }
        }
    }

    /// The plugin instance, whether or not it's enabled. `nil` if it isn't loaded.
    func plugin(_ pluginID: String) -> (any IBuddyPlugin)? {
        loaded.first { $0.manifest.id == pluginID }?.plugin
    }

    // MARK: States

    private func isOffering(_ state: PluginState?) -> Bool {
        switch state {
        case .active, .degraded: true
        case .disabled, .incompatible, nil: false
        }
    }

    private func computeStates() -> [String: PluginState] {
        var states: [String: PluginState] = [:]
        var enabled: [Loaded] = []
        for entry in loaded {
            if entry.plugin == nil {
                states[entry.manifest.id] = .incompatible(targets: entry.manifest.sdkVersion)
            } else if !isEnabled(entry.manifest.id) {
                states[entry.manifest.id] = .disabled
            } else {
                enabled.append(entry)
            }
        }
        let cycleMembers = Self.cycleMembers(among: enabled.map(\.manifest))
        for entry in enabled {
            var reasons = entry.manifest.requires.compactMap { missingReason(for: $0) }
            if cycleMembers.contains(entry.manifest.id) { reasons.append(.dependencyCycle) }
            states[entry.manifest.id] = reasons.isEmpty ? .active : .degraded(reasons)
        }
        return states
    }

    /// Why `key` can't be served, or `nil` if an enabled plugin provides it.
    private func missingReason(for key: ServiceKey) -> DegradedReason? {
        let providers = loaded.filter { $0.plugin != nil && $0.manifest.provides.contains(key) }
        if providers.contains(where: { isEnabled($0.manifest.id) }) { return nil }
        guard let disabled = providers.first else { return .missingService(key) }
        return .providerDisabled(key, provider: disabled.manifest.id)
    }

    /// The plugins that are part of a dependency loop (Tarjan's strongly connected components).
    private static func cycleMembers(among manifests: [PluginManifest]) -> Set<String> {
        var providersByKey: [ServiceKey: [String]] = [:]
        for manifest in manifests {
            for key in manifest.provides { providersByKey[key, default: []].append(manifest.id) }
        }
        let edges: [String: [String]] = Dictionary(
            uniqueKeysWithValues: manifests.map { manifest in
                (manifest.id, manifest.requires.flatMap { providersByKey[$0] ?? [] })
            })

        var index = 0
        var indices: [String: Int] = [:]
        var lowLinks: [String: Int] = [:]
        var stack: [String] = []
        var onStack: Set<String> = []
        var members: Set<String> = []

        func connect(_ node: String) {
            indices[node] = index
            lowLinks[node] = index
            index += 1
            stack.append(node)
            onStack.insert(node)
            for next in edges[node] ?? [] {
                if indices[next] == nil {
                    connect(next)
                    lowLinks[node] = min(lowLinks[node] ?? 0, lowLinks[next] ?? 0)
                } else if onStack.contains(next) {
                    lowLinks[node] = min(lowLinks[node] ?? 0, indices[next] ?? 0)
                }
            }
            guard lowLinks[node] == indices[node] else { return }
            var component: [String] = []
            while let top = stack.popLast() {
                onStack.remove(top)
                component.append(top)
                if top == node { break }
            }
            if component.count > 1 { members.formUnion(component) }
        }

        for manifest in manifests where indices[manifest.id] == nil { connect(manifest.id) }
        return members
    }

    /// A plugin id as a model-safe identifier: lowercase letters, digits and underscores.
    private static func modelSafe(_ pluginID: String) -> String {
        String(pluginID.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }
}
