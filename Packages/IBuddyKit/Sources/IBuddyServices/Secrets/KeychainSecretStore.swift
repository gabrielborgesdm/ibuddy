internal import Foundation
public import IBuddyCore
public import IBuddyPluginSDK

/// Secrets in the Keychain, each plugin in its own namespace.
///
/// A plugin's secrets live under their own Keychain service name, so one plugin can't read another's
/// even when both use the same key. Values are never logged.
public struct KeychainSecretStore: SecretStore {
    private let keychain: any KeychainAccess
    private let service: String
    private let logSink: any LogSink

    /// Creates a store for one plugin.
    ///
    /// `namespace` is normally the plugin's id.
    public init(
        keychain: any KeychainAccess,
        namespace: String,
        servicePrefix: String = "dev.ibuddy.secrets",
        logSink: any LogSink = DiscardingLogSink()
    ) {
        self.keychain = keychain
        self.service = "\(servicePrefix).\(namespace)"
        self.logSink = logSink
    }

    public func secret(forKey key: String) async throws -> String? {
        let data = try keychain.read(service: service, account: key)
        logSink.log(.debug, "Read secret '\(key)' in \(service): \(data == nil ? "missing" : "found")")
        return data.flatMap { String(bytes: $0, encoding: .utf8) }
    }

    public func setSecret(_ secret: String?, forKey key: String) async throws {
        try keychain.write(secret.map { Data($0.utf8) }, service: service, account: key)
        logSink.log(.debug, "\(secret == nil ? "Removed" : "Stored") secret '\(key)' in \(service)")
    }
}
