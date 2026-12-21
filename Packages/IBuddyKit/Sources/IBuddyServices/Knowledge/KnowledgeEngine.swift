public import Foundation
public import IBuddyPluginSDK
internal import os

/// The retrieval service of the platform (ADR 0023).
///
/// Plugins reach it only through ``index(for:)``, a handle bound to their id. Each owner has its own SQLite file,
/// so a plugin can't read, search or learn of another plugin's sources. The engine knows nothing about what a
/// source holds: it chunks the typed blocks a source emits, indexes them by words and by meaning, and searches.
public actor KnowledgeEngine {
    struct Entry {
        var source: any KnowledgeSource
        var owner: String
        var cloudAllowed: Bool
    }

    struct Runtime {
        var phase: SourceStatus.Phase = .idle
        var done = 0
        var total = 0
        var inCloud: [String] = []
        var unreadable: [UnreadableFile] = []
        var updatedAt: Date?
    }

    let directory: URL
    let embedding: any SearchEmbedding
    let now: @Sendable () -> Date
    let isProtectedDataAvailable: @Sendable () -> Bool
    /// Asks the system to protect an index folder with a class.
    ///
    /// On the iPhone this sets the file attribute.
    let protect: @Sendable (URL, FileProtectionType) -> Void
    let logger = Logger(subsystem: "dev.ibuddy", category: "knowledge")
    /// How long a search waits for the search model to load before matching words only.
    let searchLoadDeadline: Duration

    var entries: [String: Entry] = [:]
    var runtimes: [String: Runtime] = [:]
    var stores: [String: KnowledgeStore] = [:]
    var running: [String: Task<Void, Never>] = [:]
    /// The documents per format of each source, read from the index when a run ends rather than on every status.
    var countCache: [String: [String: Int]] = [:]
    var modelState: SearchModelState = .notDownloaded
    private var listeners: [UUID: AsyncStream<[SourceStatus]>.Continuation] = [:]

    /// Creates the engine.
    ///
    /// - Parameters:
    ///   - directory: Where the indexes live: the app group's container. It is protected until the first unlock.
    ///   - embedding: The search model. Without it, search matches words only.
    ///   - searchLoadDeadline: How long a search waits for the model to load.
    ///   - now: The clock.
    ///   - isProtectedDataAvailable: Whether files protected until the first unlock can be read: false only
    ///     before the first unlock after a restart, not merely while the phone is locked. The index is not opened
    ///     while it is false.
    ///   - protect: Applies a file protection class to an index folder. The default sets it on the iPhone and does
    ///     nothing on a Mac; tests pass their own to see which class is asked for.
    public init(
        directory: URL, embedding: any SearchEmbedding = NoSearchModel(),
        searchLoadDeadline: Duration = .seconds(2), now: @escaping @Sendable () -> Date = { Date() },
        isProtectedDataAvailable: @escaping @Sendable () -> Bool = { true },
        protect: @escaping @Sendable (URL, FileProtectionType) -> Void = KnowledgeEngine.protectOnDevice
    ) {
        self.directory = directory
        self.embedding = embedding
        self.searchLoadDeadline = searchLoadDeadline
        self.now = now
        self.isProtectedDataAvailable = isProtectedDataAvailable
        self.protect = protect
    }

    /// The default: protect the folder until the first unlock, on the iPhone.
    public static let protectOnDevice: @Sendable (URL, FileProtectionType) -> Void = { folder, kind in
        #if os(iOS)
            try? FileManager.default.setAttributes([.protectionKey: kind], ofItemAtPath: folder.path)
        #endif
    }

    // MARK: Handles

    /// The retrieval handle of one plugin: it sees only the sources that plugin registers.
    public nonisolated func index(for pluginID: String) -> any KnowledgeIndex {
        ScopedKnowledgeIndex(engine: self, owner: pluginID)
    }

    // MARK: Stores

    func store(for owner: String) throws -> KnowledgeStore {
        if let existing = stores[owner] { return existing }
        guard isProtectedDataAvailable() else { throw KnowledgeError.protectedDataUnavailable }
        let folder = directory.appending(path: "knowledge").appending(path: Self.folderName(for: owner))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Until the first unlock, not while locked: the background task has to read and write the index with the
        // phone locked, which `.complete` would forbid.
        protect(folder, .completeUntilFirstUserAuthentication)
        let store = try KnowledgeStore(url: folder.appending(path: "index.sqlite"))
        stores[owner] = store
        return store
    }

    /// A folder name that is the same for the same plugin id and safe for any id.
    static func folderName(for owner: String) -> String {
        "o-"
            + owner.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") ? $0 : "_" }
            .map(String.init).joined()
    }

    // MARK: Registration

    func register(_ source: any KnowledgeSource, owner: String) async throws {
        if let existing = entries[source.id], existing.owner != owner { throw KnowledgeError.sourceIDTaken(source.id) }
        let store = try store(for: owner)
        let cloudAllowed = try store.cloudAllowed(sourceID: source.id, fallback: source.dataPolicy.cloudAllowed)
        try store.upsertSource(id: source.id, name: source.name, cloudAllowed: cloudAllowed)
        entries[source.id] = Entry(source: source, owner: owner, cloudAllowed: cloudAllowed)
        var runtime = runtimes[source.id] ?? Runtime()
        runtime.updatedAt = runtime.updatedAt ?? (try? store.indexedAt(sourceID: source.id))
        runtimes[source.id] = runtime
        refreshCounts(sourceID: source.id, in: store)
        publish()
        scheduleIndex(sourceID: source.id)
    }

    func unregister(sourceID: String, owner: String) async throws {
        let entry = try owned(sourceID, by: owner)
        running[sourceID]?.cancel()
        await running[sourceID]?.value
        running[sourceID] = nil
        let store = try store(for: entry.owner)
        try store.deleteSource(sourceID)
        entries[sourceID] = nil
        runtimes[sourceID] = nil
        countCache[sourceID] = nil
        // The owner's file goes with its last source, so nothing of a disconnected source stays on the device.
        if (try? store.sourceCount()) == 0 { removeStore(of: entry.owner) }
        publish()
    }

    /// Closes the owner's index and deletes its files.
    private func removeStore(of owner: String) {
        stores[owner] = nil
        let folder = directory.appending(path: "knowledge").appending(path: Self.folderName(for: owner))
        for name in ["index.sqlite", "index.sqlite-wal", "index.sqlite-shm"] {
            do {
                try FileManager.default.removeItem(at: folder.appending(path: name))
            } catch {
                if (error as? CocoaError)?.code != .fileNoSuchFile {
                    logger.error("Couldn't delete the index file: \(error.localizedDescription, privacy: .private)")
                }
            }
        }
    }

    /// Reads the per-format document counts of a source into the cache.
    func refreshCounts(sourceID: String, in store: KnowledgeStore) {
        countCache[sourceID] = (try? store.counts(sourceID: sourceID)) ?? countCache[sourceID] ?? [:]
    }

    func owned(_ sourceID: String, by owner: String) throws -> Entry {
        guard let entry = entries[sourceID], entry.owner == owner else { throw KnowledgeError.unknownSource(sourceID) }
        return entry
    }

    // MARK: What the agent and the screens ask

    /// The sources a plugin owns, with the data policy the agent applies to everything the plugin returns.
    public func ownedSources(of pluginID: String) -> [OwnedSource] {
        entries.filter { $0.value.owner == pluginID }.map { id, entry in
            OwnedSource(
                id: id, name: entry.source.name, dataPolicy: DataPolicy(cloudAllowed: entry.cloudAllowed),
                trust: entry.source.trust)
        }.sorted { $0.id < $1.id }
    }

    /// Lets cloud models read a source, or not.
    ///
    /// It doesn't recall what was already sent.
    public func setCloudAllowed(_ allowed: Bool, sourceID: String) throws {
        guard var entry = entries[sourceID] else { throw KnowledgeError.unknownSource(sourceID) }
        try store(for: entry.owner).setCloudAllowed(allowed, sourceID: sourceID)
        entry.cloudAllowed = allowed
        entries[sourceID] = entry
        publish()
    }

    /// Every source of every owner, for the Sources screen.
    public func statuses() async -> [SourceStatus] {
        modelState = await embedding.state()
        return currentStatuses()
    }

    /// The statuses now, and again whenever one changes.
    public func statusUpdates() -> AsyncStream<[SourceStatus]> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: [SourceStatus].self, bufferingPolicy: .bufferingNewest(1))
        listeners[id] = continuation
        continuation.yield(currentStatuses())
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeListener(id) }
        }
        return stream
    }

    private func removeListener(_ id: UUID) { listeners[id] = nil }

    func currentStatuses() -> [SourceStatus] {
        entries.keys.sorted().compactMap { status(of: $0) }
    }

    func status(of sourceID: String) -> SourceStatus? {
        guard let entry = entries[sourceID] else { return nil }
        let runtime = runtimes[sourceID] ?? Runtime()
        return SourceStatus(
            id: sourceID, name: entry.source.name, ownerPluginID: entry.owner, phase: runtime.phase,
            filesDone: runtime.done, filesTotal: runtime.total, updatedAt: runtime.updatedAt,
            counts: countCache[sourceID] ?? [:], inCloud: runtime.inCloud.count,
            unreadable: runtime.unreadable, cloudAllowed: entry.cloudAllowed, model: modelState)
    }

    func publish() {
        let statuses = currentStatuses()
        for continuation in listeners.values { continuation.yield(statuses) }
    }

    func update(_ sourceID: String, _ change: (inout Runtime) -> Void) {
        var runtime = runtimes[sourceID] ?? Runtime()
        change(&runtime)
        runtimes[sourceID] = runtime
    }
}

/// A plugin's view of the engine: every call carries the plugin's id, so it can't reach another plugin's sources.
struct ScopedKnowledgeIndex: KnowledgeIndex {
    let engine: KnowledgeEngine
    let owner: String

    func register(_ source: any KnowledgeSource) async throws { try await engine.register(source, owner: owner) }

    func unregister(sourceID: String) async throws { try await engine.unregister(sourceID: sourceID, owner: owner) }

    func sourceIDs() async -> [String] { await engine.ownedSources(of: owner).map(\.id) }

    func status(of sourceID: String) async -> SourceStatus? {
        guard await engine.ownedSources(of: owner).contains(where: { $0.id == sourceID }) else { return nil }
        return await engine.statuses().first { $0.id == sourceID }
    }

    func reindex(sourceID: String) async throws {
        _ = try await engine.owned(sourceID, by: owner)
        await engine.index(sourceID: sourceID, force: true)
    }

    func reindex(sourceID: String, path: String) async throws {
        _ = try await engine.owned(sourceID, by: owner)
        try await engine.reindexDocument(sourceID: sourceID, id: path)
    }

    func search(_ request: SearchRequest) async throws -> SearchResults {
        try await engine.search(request, owner: owner)
    }
}

/// Tells the agent which knowledge sources a plugin owns, so it can apply their data policy to the plugin's results.
public protocol OwnedSourceProviding: Sendable {
    /// The sources owned by `pluginID`.
    func ownedSources(of pluginID: String) async -> [OwnedSource]
}

extension KnowledgeEngine: OwnedSourceProviding {}
