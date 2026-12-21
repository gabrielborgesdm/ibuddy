import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyServices
import IBuddyUI
import Synchronization
import UIKit
import os

/// The retrieval engine, the search model and what keeps the index up to date (ADR 0023).
struct KnowledgeStack: Sendable {
    let engine: KnowledgeEngine
    /// The search model, or `nil` when the launch searches by words only (tests).
    let assets: SearchModelAssets?
    let scheduler: IndexScheduler
    /// Registers the connected sources at launch, and again until it works.
    let lifecycle = KnowledgeLifecycle()
    /// The folder of plugin storage and extracted text.
    let base: URL
    /// The plugin file access: a security-scoped bookmark per plugin and folder.
    private let bookmarks: AppGroupPluginStorage

    /// The Background Assets pack that holds the model in Release builds.
    static let assetPackID = "search-model"

    @MainActor
    init(configuration: AppEnvironment.Configuration, base: URL) {
        self.base = base
        bookmarks = AppGroupPluginStorage(directory: base, pluginID: "file-bookmarks")
        let embedding: SearchModelAssets?
        if configuration.inMemory {
            embedding = nil
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? base
            let backend: any SearchModelBackend
            #if DEBUG
                backend = BundledSearchModel(folder: Bundle.main.url(forResource: "SearchModel", withExtension: nil))
            #else
                backend = BackgroundAssetsSearchModel(packID: Self.assetPackID)
            #endif
            let hash = (Bundle.main.object(forInfoDictionaryKey: "IBuddySearchModelSHA256") as? String)
                .flatMap { $0.isEmpty ? nil : $0 }
            embedding = SearchModelAssets(
                backend: backend, storage: SystemStorageSpace(directory: base),
                compiledDirectory: caches.appending(path: "search-model", directoryHint: .isDirectory),
                expectedSHA256: hash)
        }
        let probe = ProtectedFilesProbe(directory: base)
        engine = KnowledgeEngine(
            directory: base, embedding: embedding ?? NoSearchModel(),
            isProtectedDataAvailable: { probe.isAvailable })
        assets = embedding
        scheduler = IndexScheduler(engine: engine, assets: embedding)
    }

    /// The file access of one plugin.
    func files(for pluginID: String) -> any FileAccess {
        BookmarkFileAccess(
            pluginID: pluginID, bookmarks: bookmarks,
            textCacheDirectory: base.appending(path: "text-cache", directoryHint: .isDirectory))
    }
}

/// What Settings › Sources asks of the app, answered by the engine, the search model and the plugins' connectors.
struct LiveSourcesController: SourcesControlling {
    let stack: KnowledgeStack
    let catalog: PluginCatalog

    func statusUpdates() -> AsyncStream<[SourceStatus]> {
        AsyncStream { continuation in
            let task = Task { [engine = stack.engine] in
                for await statuses in await engine.statusUpdates() { continuation.yield(statuses) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func connectors() -> [any SourceConnector] { catalog.sourceConnectors() }

    func modelDownloadSize() async -> Int64 { await stack.assets?.downloadSize() ?? 0 }

    func startModelDownload(allowCellular: Bool) async -> SearchModelAssets.Start {
        guard let assets = stack.assets else { return .alreadyAvailable }
        let start = await assets.startDownload(allowCellular: allowCellular)
        if start == .alreadyAvailable { await assets.prepare() }
        return start
    }

    func waitForWiFi() async { await stack.assets?.waitForWiFi() }

    func modelState() async -> SearchModelState? { await stack.assets?.state() }

    func cancelModelDownload() async { await stack.assets?.cancelDownload() }

    func setCloudAllowed(_ allowed: Bool, sourceID: String) async throws {
        try await stack.engine.setCloudAllowed(allowed, sourceID: sourceID)
    }

    func reindex(sourceID: String) async { await stack.scheduler.reindex(sourceID: sourceID) }

    func downloadMissingFiles(sourceID: String) async { await stack.engine.downloadMissingFiles(sourceID: sourceID) }
}

/// Opens the notes and files an answer cites, through the plugin that owns them.
struct CatalogNotePreviewer: NotePreviewing {
    let catalog: PluginCatalog

    func preview(of citation: NoteCitation) async -> SourcePreview {
        guard let previewer = catalog.sourcePreviewers().first(where: { $0.pluginID == citation.pluginID }) else {
            return SourcePreview(title: citation.title, content: .unavailable)
        }
        return await previewer.preview(of: citation)
    }
}

/// Keeps the connected sources registered with the retrieval engine.
///
/// A vault must be registered before an answer reads it: a vault the engine doesn't know has no switch for the cloud.
/// Registering fails before the first unlock after a restart, so a failure is tried again when protected data becomes
/// available, and when the app becomes active.
final class KnowledgeLifecycle: Sendable {
    private struct State {
        var restored = false
        var starter: Task<Void, Never>?
        var watcher: Task<Void, Never>?
        var scheduler: Task<Void, Never>?
    }

    private let state = Mutex(State())
    private let logger = Logger(subsystem: "dev.ibuddy", category: "knowledge-lifecycle")

    /// Registers the sources, starts the scheduler (keeping its task) and, if registering failed, waits for protected
    /// data to retry.
    ///
    /// Calling it again does nothing.
    func start(restore: @escaping @Sendable () async -> Bool, scheduler: IndexScheduler) {
        state.withLock { values in
            guard values.starter == nil else { return }
            values.starter = Task { [weak self] in
                guard let self else { return }
                let restored = await restore()
                state.withLock { $0.restored = restored }
                if !restored {
                    logger.error("Some sources couldn't be registered; trying again when data is available")
                }
                let running = scheduler.start()
                state.withLock { $0.scheduler = running }
            }
            values.watcher = Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(
                    named: UIApplication.protectedDataDidBecomeAvailableNotification)
                {
                    await self?.retryRestore(restore)
                }
            }
        }
    }

    /// Registers the sources again when an earlier try failed.
    func retryRestore(_ restore: @Sendable () async -> Bool) async {
        guard !state.withLock({ $0.restored }) else { return }
        let restored = await restore()
        state.withLock { $0.restored = restored }
    }

    deinit {
        state.withLock { values in
            values.starter?.cancel()
            values.watcher?.cancel()
            values.scheduler?.cancel()
        }
    }
}
