internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
internal import Synchronization
internal import os

/// Approves every confirmation, and counts how many times the user was asked.
final class CountingApprover: ConfirmationPresenter, Sendable {
    private let asked = Mutex(0)

    var count: Int { asked.withLock { $0 } }

    func confirm(_: ConfirmationRequest) async -> ConfirmationAnswer {
        asked.withLock { $0 += 1 }
        return .approve(alwaysAllow: false)
    }
}

/// A plugin context for evals: permissions are granted, storage is in memory and the network is unreachable.
struct EvalPluginContext: PluginContext {
    let pluginID: String
    let storage: any PluginStorage = MemoryStorage()
    let secrets: any SecretStore = MemorySecrets()
    let permissions: any PermissionsBroker = GrantedPermissions()
    let http: any HTTPClient = OfflineHTTP()
    let logger: Logger
    let knowledge: any KnowledgeIndex
    let files: any FileAccess

    init(
        pluginID: String, knowledge: any KnowledgeIndex = UnavailableKnowledgeIndex(),
        files: any FileAccess = UnavailableFileAccess()
    ) {
        self.pluginID = pluginID
        self.knowledge = knowledge
        self.files = files
        self.logger = Logger(subsystem: "dev.ibuddy.evals", category: pluginID)
    }

    func service<Service: PluginService>(_: Service.Type) -> Service? { nil }
}

private struct GrantedPermissions: PermissionsBroker {
    func status(of _: SystemPermission) async -> PermissionStatus { .granted }
    func request(_: SystemPermission) async -> PermissionResult { .granted }
}

private struct OfflineHTTP: HTTPClient {
    func send(_: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.notConnectedToInternet) }
}

final class MemoryStorage: PluginStorage {
    private let values = Mutex<[String: Data]>([:])

    func data(forKey key: String) async throws -> Data? { values.withLock { $0[key] } }

    func set(_ data: Data?, forKey key: String) async throws { values.withLock { $0[key] = data } }
}

private final class MemorySecrets: SecretStore {
    private let values = Mutex<[String: String]>([:])

    func secret(forKey key: String) async throws -> String? { values.withLock { $0[key] } }

    func setSecret(_ secret: String?, forKey key: String) async throws { values.withLock { $0[key] = secret } }
}
