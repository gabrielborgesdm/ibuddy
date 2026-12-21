internal import Foundation
internal import IBuddyPluginSDK
internal import Synchronization
internal import os

#if os(iOS)
    internal import BackgroundTasks
#endif

/// Decides when the engine indexes (ADR 0023): when a source connects (the engine does that itself), at launch, when
/// the app becomes active, on Reindex, and in a background processing task that continues a first index or catches up.
///
/// The model never loads in an extension: an extension builds its engine with ``NoSearchModel`` and never creates a
/// scheduler.
public final class IndexScheduler: Sendable {
    /// The suffix of the background task's identifier after the bundle id.
    public static let taskIdentifierSuffix = ".knowledge.index"

    private let engine: KnowledgeEngine
    private let assets: SearchModelAssets?
    private let logger = Logger(subsystem: "dev.ibuddy", category: "index-scheduler")

    /// Creates the scheduler.
    ///
    /// - Parameters:
    ///   - engine: The engine whose sources it keeps up to date.
    ///   - assets: The search model, loaded in the background at launch so the first search can use it.
    public init(engine: KnowledgeEngine, assets: SearchModelAssets? = nil) {
        self.engine = engine
        self.assets = assets
    }

    /// Launch: starts watching the search model, loads it, and brings every source up to date.
    ///
    /// The returned task runs until cancelled.
    @discardableResult
    public func start() -> Task<Void, Never> {
        Task { [engine, assets] in
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await engine.observeSearchModel() }
                group.addTask {
                    await assets?.prepare()
                    await engine.catchUp()
                }
            }
        }
    }

    /// The app became active: a cheap check of modification dates and sizes, then only what changed is read.
    public func becameActive() async { await engine.catchUp() }

    /// Reindex: reads every file of the source again.
    public func reindex(sourceID: String) async { await engine.index(sourceID: sourceID, force: true) }

    #if os(iOS)
        /// Registers the processing task.
        ///
        /// Call once at launch, before the app finishes launching.
        ///
        /// The identifier must be listed under `BGTaskSchedulerPermittedIdentifiers` in `Info.plist`, and
        /// `processing` under `UIBackgroundModes`.
        public func registerBackgroundTask(bundleID: String) {
            BGTaskScheduler.shared.register(
                forTaskWithIdentifier: bundleID + Self.taskIdentifierSuffix, using: nil
            ) { [engine] task in
                // SAFETY: the system hands the task to this handler alone, and `setTaskCompleted` may be called
                // from any thread.
                nonisolated(unsafe) let task = task
                // The system allows one completion: the work finishing and the expiration handler can race.
                let completed = Mutex(false)
                let complete: @Sendable (Bool) -> Void = { success in
                    let first = completed.withLock { done in
                        defer { done = true }
                        return !done
                    }
                    if first { task.setTaskCompleted(success: success) }
                }
                let work = Task {
                    await engine.catchUp()
                    complete(!Task.isCancelled)
                }
                task.expirationHandler = {
                    work.cancel()
                    complete(false)
                }
            }
        }

        /// Asks the system to run the processing task later, when a first index didn't finish.
        public func scheduleBackgroundTask(bundleID: String) {
            let request = BGProcessingTaskRequest(identifier: bundleID + Self.taskIdentifierSuffix)
            request.requiresNetworkConnectivity = false
            request.requiresExternalPower = false
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                logger.error("Couldn't schedule the index task: \(error.localizedDescription, privacy: .public)")
            }
        }
    #endif
}
