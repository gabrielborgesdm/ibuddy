public import IBuddyPluginSDK
public import os

/// Finds the implementation of a service a plugin requires.
///
/// The agent's service registry implements it, resolving lazily on every call so enabling or disabling a
/// plugin takes effect without a restart.
public protocol ServiceResolving: Sendable {
    /// The implementation provided under `key`, or `nil` if no enabled plugin provides it.
    func resolve(_ key: ServiceKey) -> (any PluginService)?
}

/// The context handed to a real plugin: its own storage and secrets, the shared broker and HTTP client.
public struct LivePluginContext: PluginContext {
    public let pluginID: String
    public let storage: any PluginStorage
    public let secrets: any SecretStore
    public let permissions: any PermissionsBroker
    public let http: any HTTPClient
    public let logger: Logger
    public let knowledge: any KnowledgeIndex
    public let files: any FileAccess
    private let services: any ServiceResolving

    /// Creates a context for one plugin.
    public init(
        pluginID: String, storage: any PluginStorage, secrets: any SecretStore, permissions: any PermissionsBroker,
        http: any HTTPClient, services: any ServiceResolving,
        knowledge: any KnowledgeIndex = UnavailableKnowledgeIndex(),
        files: any FileAccess = UnavailableFileAccess(), subsystem: String = "dev.ibuddy"
    ) {
        self.knowledge = knowledge
        self.files = files
        self.pluginID = pluginID
        self.storage = storage
        self.secrets = secrets
        self.permissions = permissions
        self.http = http
        self.services = services
        self.logger = Logger(subsystem: subsystem, category: pluginID)
    }

    public func service<Service: PluginService>(_: Service.Type) -> Service? {
        services.resolve(Service.serviceKey) as? Service
    }
}
