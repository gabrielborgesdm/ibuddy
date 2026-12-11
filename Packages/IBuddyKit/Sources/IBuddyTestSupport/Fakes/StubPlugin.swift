public import IBuddyPluginSDK

/// A plugin whose tools, services and context come from the test.
public struct StubPlugin: IBuddyPlugin {
    // The protocol wants a static manifest, but tests need many plugins. Use `registration(...)`, which
    // carries the real manifest.
    public static let manifest = PluginManifest(
        id: "test.stub", name: "Stub", version: SemanticVersion(1, 0, 0), summary: "Stub")

    private let stubTools: [any AssistantTool]
    private let services: [ServiceKey: any PluginService]
    private let contextText: String?
    /// The context the plugin was created with, so a test can reach its storage.
    public let context: any PluginContext

    public init(context: any PluginContext) {
        self.init(context: context, tools: [], services: [:], contextText: nil)
    }

    private init(
        context: any PluginContext, tools: [any AssistantTool], services: [ServiceKey: any PluginService],
        contextText: String?
    ) {
        self.context = context
        self.stubTools = tools
        self.services = services
        self.contextText = contextText
    }

    public func tools() async -> [any AssistantTool] { stubTools }

    public func contextProviders() -> [any ContextProvider] {
        contextText.map { [FixedContext(text: $0)] } ?? []
    }

    public func service(for key: ServiceKey) -> (any PluginService)? { services[key] }

    /// A registration for a stub plugin with the given manifest.
    public static func registration(
        _ manifest: PluginManifest, tools: [any AssistantTool] = [], services: [any PluginService] = [],
        contextText: String? = nil
    ) -> PluginRegistration {
        let byKey = Dictionary(uniqueKeysWithValues: services.map { (type(of: $0).serviceKey, $0) })
        return PluginRegistration(manifest: manifest) { context in
            Self(context: context, tools: tools, services: byKey, contextText: contextText)
        }
    }

    private struct FixedContext: ContextProvider {
        let text: String
        func context(for _: ToolContext) async -> String? { text }
    }
}

/// A service implementation for tests.
public struct StubService: PluginService {
    public static let serviceKey: ServiceKey = "test.stub-service"
    /// A label tests use to tell implementations apart.
    public let label: String

    public init(label: String = "stub") { self.label = label }
}
