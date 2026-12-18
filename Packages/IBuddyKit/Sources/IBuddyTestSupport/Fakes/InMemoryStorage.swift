public import Foundation
public import IBuddyPluginSDK

/// Plugin storage that lives in memory.
public actor InMemoryStorage: PluginStorage {
    private var values: [String: Data] = [:]

    /// Creates empty storage.
    public init() {}

    public func data(forKey key: String) async throws -> Data? { values[key] }

    public func set(_ data: Data?, forKey key: String) async throws { values[key] = data }
}

/// A secret store that lives in memory.
public actor InMemorySecretStore: SecretStore {
    private var values: [String: String] = [:]

    /// Creates an empty store.
    public init() {}

    public func secret(forKey key: String) async throws -> String? { values[key] }

    public func setSecret(_ secret: String?, forKey key: String) async throws { values[key] = secret }
}
