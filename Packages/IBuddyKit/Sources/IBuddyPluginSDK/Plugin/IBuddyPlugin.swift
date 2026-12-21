/// A plugin: a bundle of tools, result cards, context and settings.
///
/// Native plugins are compiled into the app. Declare one by conforming to this protocol and registering
/// it in the app's plugin catalog.
public protocol IBuddyPlugin: Sendable {
    /// What the plugin declares about itself.
    static var manifest: PluginManifest { get }

    /// Creates the plugin. It gets its own storage, secrets, permissions and HTTP client through `context`.
    init(context: any PluginContext)

    /// The tools the plugin offers to the model.
    func tools() async -> [any AssistantTool]

    /// Contributes text to every request's context.
    func contextProviders() -> [any ContextProvider]

    /// Draws result cards for the attachments the plugin's tools return.
    func renderers() -> [any ResultRenderer]

    /// The plugin's own settings, if any.
    func settings() -> PluginSettings?

    /// The implementation of a service the manifest says the plugin provides.
    func service(for key: ServiceKey) -> (any PluginService)?

    /// How the Sources screen connects this plugin's sources from a folder the user chooses.
    func sourceConnectors() -> [any SourceConnector]

    /// How a citation of this plugin's sources is previewed.
    func sourcePreviewers() -> [any SourcePreviewer]
}

extension IBuddyPlugin {
    /// No context.
    public func contextProviders() -> [any ContextProvider] { [] }
    /// No custom cards.
    public func renderers() -> [any ResultRenderer] { [] }
    /// No settings.
    public func settings() -> PluginSettings? { nil }
    /// No services.
    public func service(for _: ServiceKey) -> (any PluginService)? { nil }
    /// No sources to connect.
    public func sourceConnectors() -> [any SourceConnector] { [] }
    /// Nothing to preview.
    public func sourcePreviewers() -> [any SourcePreviewer] { [] }
}

/// A service one plugin provides and others require, resolved with ``PluginContext/service(_:)``.
public protocol PluginService: Sendable {
    /// The key plugins use in `provides` and `requires`.
    static var serviceKey: ServiceKey { get }
}

/// Contributes text to the context of every request.
public protocol ContextProvider: Sendable {
    /// The text to add, or `nil` for none.
    func context(for context: ToolContext) async -> String?
}

/// A setting a plugin exposes in Settings.
public struct PluginToggle: Sendable, Hashable {
    /// The key the value is stored under in the plugin's storage.
    public let key: String
    /// The label shown to the user.
    public let title: String
    /// The value before the user changes it.
    public let defaultValue: Bool

    /// Creates a toggle.
    public init(key: String, title: String, defaultValue: Bool) {
        self.key = key
        self.title = title
        self.defaultValue = defaultValue
    }
}

/// The settings a plugin shows under its name in Settings.
public struct PluginSettings: Sendable, Hashable {
    /// The section title.
    public let title: String
    /// On/off settings.
    public let toggles: [PluginToggle]

    /// Creates settings.
    public init(title: String, toggles: [PluginToggle] = []) {
        self.title = title
        self.toggles = toggles
    }
}
