internal import Foundation
public import IBuddyPluginSDK
internal import os

/// What the plugin knows about the vaults connected to it.
///
/// The index holds the notes' text, but the vault's name and the code that reads it live here, so the plugin
/// keeps the names in its own storage and builds an ``ObsidianVault`` for each one when it is asked.
actor VaultRegistry {
    private let context: any PluginContext
    private var vaults: [String: ObsidianVault] = [:]
    /// What was last seen of each vault, for the confirmations, which can't wait for a vault.
    nonisolated let cache = VaultCache()
    private static let namesKey = "vault-names"

    init(context: any PluginContext) { self.context = context }

    /// The plugin's handle on the retrieval service.
    nonisolated var knowledge: any KnowledgeIndex { context.knowledge }

    /// The vault `sourceID`, or `nil` when it was never connected here.
    func vault(_ sourceID: String) async -> ObsidianVault? {
        if let known = vaults[sourceID] { return known }
        guard let name = await names()[sourceID] else { return nil }
        let vault = ObsidianVault(sourceID: sourceID, name: name, files: context.files, cache: cache)
        vaults[sourceID] = vault
        return vault
    }

    /// Every connected vault, in the order they were connected.
    func all() async -> [ObsidianVault] {
        var result: [ObsidianVault] = []
        for (id, _) in await names().sorted(by: { $0.key < $1.key }) {
            if let vault = await vault(id) { result.append(vault) }
        }
        return result
    }

    /// Every connected vault, or an error when the plugin's storage can't be read yet (before the first unlock).
    func allOrThrow() async throws -> [ObsidianVault] {
        let stored = try await storedNames()
        var result: [ObsidianVault] = []
        for (id, _) in stored.sorted(by: { $0.key < $1.key }) {
            if let vault = await vault(id) { result.append(vault) }
        }
        return result
    }

    /// The name a vault was saved under, or `nil`.
    func name(of sourceID: String) async -> String? { await names()[sourceID] }

    func add(sourceID: String, name: String) async throws {
        var current = await names()
        current[sourceID] = name
        try await save(current)
        vaults[sourceID] = nil
    }

    func remove(sourceID: String) async throws {
        var current = await names()
        current[sourceID] = nil
        try await save(current)
        vaults[sourceID] = nil
        cache.remove(sourceID)
    }

    private func names() async -> [String: String] { (try? await storedNames()) ?? [:] }

    private func storedNames() async throws -> [String: String] {
        guard let data = try await context.storage.data(forKey: Self.namesKey) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    private func save(_ names: [String: String]) async throws {
        try await context.storage.set(try JSONEncoder().encode(names), forKey: Self.namesKey)
    }
}

/// Connects a vault the user chose in Settings › Sources.
struct ObsidianConnector: SourceConnector {
    let pluginID: String
    let context: any PluginContext
    let registry: VaultRegistry

    private static let logger = Logger(subsystem: "dev.ibuddy", category: "obsidian")

    var displayName: String { ObsidianPlugin.manifest.name }
    var title: String { String(localized: "obsidian.connect.title", bundle: .module) }
    var hint: String { String(localized: "obsidian.connect.hint", bundle: .module) }

    func connect(folder: URL) async throws -> String {
        let id = "vault-" + UUID().uuidString.prefix(8).lowercased()
        try await connectVault(in: folder, as: id)
        return id
    }

    func choose(_ choice: String, in folder: URL, replacing sourceID: String?) async throws -> String {
        let id = sourceID ?? "vault-" + UUID().uuidString.prefix(8).lowercased()
        let inside = await context.files.subfolders(of: folder, containing: ObsidianVault.marker)
        let previous = await previous(of: sourceID)
        guard inside.contains(choice),
            try await tryVault(.subfolder(choice, of: folder), as: id, name: choice, previous: previous)
        else { throw Self.notAVault() }
        if sourceID != nil { try await context.knowledge.reindex(sourceID: id) }
        return id
    }

    /// Forgets a vault.
    ///
    /// Whatever fails on the way, the folder's bookmark is revoked and the vault is removed from the plugin, so a vault
    /// the user disconnected can't come back; the first error is then reported.
    func disconnect(sourceID: String) async throws {
        var failure: (any Error)?
        do {
            try await context.knowledge.unregister(sourceID: sourceID)
        } catch {
            failure = error
        }
        await context.files.revokeFolder(id: sourceID)
        do {
            try await registry.remove(sourceID: sourceID)
        } catch {
            failure = failure ?? error
        }
        if let failure { throw failure }
    }

    func reconnect(sourceID: String, folder: URL) async throws {
        try await connectVault(in: folder, as: sourceID, replacing: sourceID)
        try await context.knowledge.reindex(sourceID: sourceID)
    }

    func restore() async -> Bool {
        do {
            var restored = true
            for vault in try await registry.allOrThrow() {
                do {
                    try await context.knowledge.register(ObsidianSource(vault: vault))
                } catch {
                    restored = false
                    Self.logger.error(
                        "A vault couldn't be registered: \(error.localizedDescription, privacy: .private)")
                }
            }
            return restored
        } catch {
            Self.logger.error("The vaults couldn't be read: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    // MARK: Steps

    /// What a vault was before it is replaced, so a failed attempt can put it back.
    private struct Previous {
        var bookmark: Data?
        var name: String?
    }

    private func previous(of sourceID: String?) async -> Previous? {
        guard let sourceID else { return nil }
        return Previous(
            bookmark: await context.files.grantBackup(id: sourceID), name: await registry.name(of: sourceID))
    }

    /// Connects `folder` as the vault `id`, or, when the user picked the folder that holds their vaults (on
    /// iPhone, iCloud Drive › Obsidian), the one vault inside it.
    ///
    /// - Parameters:
    ///   - folder: The folder the user picked.
    ///   - id: The id of the vault.
    ///   - sourceID: The id of the vault being chosen again. Nothing of it is lost when this fails.
    /// - Throws: A ``SourceConnectionError`` when the folder is not a vault, or holds several.
    private func connectVault(in folder: URL, as id: String, replacing sourceID: String? = nil) async throws {
        let previous = await previous(of: sourceID)
        if try await tryVault(.folder(folder), as: id, name: Self.name(of: folder), previous: previous) { return }
        let inside = await context.files.subfolders(of: folder, containing: ObsidianVault.marker)
        switch inside.count {
        case 0:
            throw Self.notAVault()
        case 1:
            if try await tryVault(.subfolder(inside[0], of: folder), as: id, name: inside[0], previous: previous) {
                return
            }
            throw Self.notAVault()
        default:
            throw SourceConnectionError(
                message: String(localized: "obsidian.connect.severalVaults", bundle: .module), choices: inside)
        }
    }

    private enum Pick {
        case folder(URL)
        case subfolder(String, of: URL)
    }

    /// Grants `pick` as `id` and registers it when it is a vault.
    ///
    /// Returns `false`, with nothing kept, when it isn't one.
    ///
    /// A vault that was already connected under `id` (`previous`) keeps its bookmark, its name and its place in the
    /// index when this fails: only the new grant is undone.
    private func tryVault(_ pick: Pick, as id: String, name: String, previous: Previous?) async throws -> Bool {
        do {
            switch pick {
            case .folder(let url): try await context.files.grantFolder(url, id: id)
            case .subfolder(let child, let parent): try await context.files.grantSubfolder(child, of: parent, id: id)
            }
        } catch {
            await rollBack(id, to: previous)
            throw Self.cannotOpen()
        }
        do {
            try await registry.add(sourceID: id, name: name)
            guard let vault = await registry.vault(id) else { throw FileAccessError.notGranted(id) }
            guard try await vault.isVault() else {
                await rollBack(id, to: previous)
                return false
            }
            try await context.knowledge.register(ObsidianSource(vault: vault))
            return true
        } catch {
            await rollBack(id, to: previous)
            if error is SourceConnectionError { throw error }
            throw Self.cannotOpen()
        }
    }

    /// Undoes a grant that didn't work: a vault that is new is forgotten, one that was connected before gets its
    /// bookmark and name back.
    private func rollBack(_ id: String, to previous: Previous?) async {
        guard let previous else {
            try? await registry.remove(sourceID: id)
            await context.files.revokeFolder(id: id)
            return
        }
        if let bookmark = previous.bookmark { await context.files.restoreGrant(bookmark, id: id) }
        if let name = previous.name { try? await registry.add(sourceID: id, name: name) }
    }

    /// "IBuddy can't open this folder": its own message, so it isn't mistaken for "not a vault".
    private static func cannotOpen() -> SourceConnectionError {
        SourceConnectionError(message: String(localized: "obsidian.connect.cannotOpen", bundle: .module))
    }

    private static func notAVault() -> SourceConnectionError {
        SourceConnectionError(message: String(localized: "obsidian.connect.notAVault", bundle: .module))
    }

    /// A vault's name is its folder's name.
    static func name(of folder: URL) -> String { folder.lastPathComponent }
}
