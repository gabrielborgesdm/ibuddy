public import Foundation
public import os

/// What the app gives each plugin: its own storage and secrets, permissions, networking and services.
public protocol PluginContext: Sendable {
    /// The id of the plugin this context belongs to.
    var pluginID: String { get }
    /// Key-value storage private to the plugin.
    var storage: any PluginStorage { get }
    /// Secrets private to the plugin.
    var secrets: any SecretStore { get }
    /// Asks the user for system permissions.
    var permissions: any PermissionsBroker { get }
    /// Makes HTTP requests, with credentials redacted in logs.
    var http: any HTTPClient { get }
    /// A logger for the plugin. Mark user content `privacy: .private`.
    var logger: Logger { get }

    /// The retrieval service, limited to this plugin's own sources.
    ///
    /// A plugin registers its sources here, and searches only them. It can't see another plugin's sources.
    var knowledge: any KnowledgeIndex { get }
    /// The folders the user chose for this plugin. It can't open another plugin's folders.
    var files: any FileAccess { get }

    /// The implementation of `service`, if a plugin that provides it is enabled.
    func service<Service: PluginService>(_ service: Service.Type) -> Service?
}

extension PluginContext {
    /// A context without a retrieval service: searches return nothing.
    public var knowledge: any KnowledgeIndex { UnavailableKnowledgeIndex() }
    /// A context without file access: every call fails.
    public var files: any FileAccess { UnavailableFileAccess() }
}

/// Key-value storage private to one plugin.
///
/// It survives the plugin being disabled.
public protocol PluginStorage: Sendable {
    /// The value stored under `key`.
    func data(forKey key: String) async throws -> Data?
    /// Stores `data` under `key`. `nil` removes it.
    func set(_ data: Data?, forKey key: String) async throws
}

/// Where a system permission stands.
public enum PermissionStatus: Sendable, Hashable {
    case notDetermined, granted, denied, restricted
}

/// The outcome of asking for a system permission.
public enum PermissionResult: Sendable, Hashable {
    /// The user allowed it.
    case granted
    /// The user denied it, or it was denied before.
    case denied
    /// The system prompt can't be shown from here, or wasn't answered in time. The app must ask.
    case needsForeground
}

/// Requests system permissions on behalf of plugins.
public protocol PermissionsBroker: Sendable {
    /// The current status, without prompting.
    func status(of permission: SystemPermission) async -> PermissionStatus
    /// Asks for the permission if it hasn't been asked for yet, and returns the outcome.
    func request(_ permission: SystemPermission) async -> PermissionResult
}

extension PermissionsBroker {
    /// Makes sure `permission` is granted, asking the user the first time.
    ///
    /// Returns `nil` when access is granted and the tool can go ahead. Otherwise returns the error result
    /// the tool should return: it names the permission for the model and carries an "Open Settings" action.
    /// When the system prompt can't be shown from where the turn runs, the result also sets
    /// ``ToolOutput/needsForegroundPermission`` so the app can ask for it and run the request again.
    public func requireAccess(to permission: SystemPermission) async -> ToolOutput? {
        let name = permission.displayName
        switch await request(permission) {
        case .granted:
            return nil
        case .denied:
            return .error(
                "Access to \(name) was denied (permission denied). "
                    + "The user can allow it in Settings \u{2192} IBuddy \u{2192} \(name).",
                actions: [.openSettings])
        case .needsForeground:
            var output = ToolOutput.error(
                "IBuddy needs access to \(name), and it can only ask for it in the app. "
                    + "Tell the user to open IBuddy to continue.",
                actions: [.openSettings])
            output.needsForegroundPermission = permission
            return output
        }
    }
}
