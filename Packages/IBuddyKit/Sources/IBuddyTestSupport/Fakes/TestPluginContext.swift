public import Foundation
public import IBuddyPluginSDK
public import os

/// A plugin context built from fakes.
public struct TestPluginContext: PluginContext {
    public let pluginID: String
    public let storage: any PluginStorage
    public let secrets: any SecretStore
    public let permissions: any PermissionsBroker
    public let http: any HTTPClient
    public let logger: Logger
    public let knowledge: any KnowledgeIndex
    public let files: any FileAccess

    /// Creates a context.
    ///
    /// Every service defaults to an in-memory fake.
    public init(
        pluginID: String = "test.plugin",
        storage: any PluginStorage = InMemoryStorage(),
        secrets: any SecretStore = InMemorySecretStore(),
        permissions: any PermissionsBroker = FakePermissions(),
        http: any HTTPClient = UnreachableHTTPClient(),
        knowledge: any KnowledgeIndex = UnavailableKnowledgeIndex(),
        files: any FileAccess = UnavailableFileAccess()
    ) {
        self.knowledge = knowledge
        self.files = files
        self.pluginID = pluginID
        self.storage = storage
        self.secrets = secrets
        self.permissions = permissions
        self.http = http
        self.logger = Logger(subsystem: "dev.ibuddy.tests", category: pluginID)
    }

    public func service<Service: PluginService>(_: Service.Type) -> Service? { nil }
}

/// An HTTP client that fails every request, so a test that makes one is caught.
public struct UnreachableHTTPClient: HTTPClient {
    /// Creates the client.
    public init() {}

    public func send(_: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}
