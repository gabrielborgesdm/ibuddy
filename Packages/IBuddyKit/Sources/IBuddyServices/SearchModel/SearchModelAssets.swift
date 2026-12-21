public import Foundation
public import IBuddyCore
public import IBuddyPluginSDK
internal import Network
internal import os

// Delivery of the search model (ADR 0023): bundled in Debug builds, an Apple-hosted Background Assets pack in
// Release. Both end with the same folder, which is checked against its manifest and the hash the app expects.

/// Where the model comes from.
public protocol SearchModelBackend: Sendable {
    /// The folder holding the model, when it is on the device. `nil` when it isn't.
    func localFolder() async -> URL?
    /// How many bytes a download is, as far as the backend knows.
    func downloadSize() async -> Int64
    /// Downloads the model and returns its folder, reporting `(received, total)` bytes.
    func download(progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL
    /// Stops a download in progress. It resumes where it stopped when started again.
    func cancelDownload() async
    /// Deletes the local copy and any partial download.
    func removeLocalCopy() async
}

/// Whether the device is on a connection the user may be paying for.
public protocol NetworkConditions: Sendable {
    /// Whether the current connection is cellular or otherwise expensive.
    func isExpensive() async -> Bool
    /// Emits whenever the connection changes, with whether it is expensive.
    func expensiveUpdates() -> AsyncStream<Bool>
}

/// The live network conditions, from `NWPathMonitor`.
public struct SystemNetworkConditions: NetworkConditions {
    /// Creates the value.
    public init() {}

    public func isExpensive() async -> Bool {
        await expensiveUpdates().first { _ in true } ?? false
    }

    public func expensiveUpdates() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { continuation.yield($0.isExpensive || $0.usesInterfaceType(.cellular)) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "dev.ibuddy.search-model.network"))
        }
    }
}

/// How much room the device has for the model.
public protocol StorageSpace: Sendable {
    /// Free bytes for important data.
    func availableBytes() -> Int64
}

/// The live free space of the volume that holds `directory`.
public struct SystemStorageSpace: StorageSpace {
    private let directory: URL

    /// Creates the value.
    public init(directory: URL) { self.directory = directory }

    public func availableBytes() -> Int64 {
        (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? Int64.max
    }
}

/// The model delivered with a Debug build: a folder in the app bundle, copied there by a build phase when
/// `Config/SearchModel/` exists.
public struct BundledSearchModel: SearchModelBackend {
    private let folder: URL?

    /// Creates the backend for `folder`, which may not exist.
    public init(folder: URL?) { self.folder = folder }

    public func localFolder() async -> URL? {
        guard let folder, FileManager.default.fileExists(atPath: folder.appending(path: "manifest.json").path) else {
            return nil
        }
        return folder
    }

    public func downloadSize() async -> Int64 { 0 }

    public func download(progress _: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        throw SearchModelError.notDownloadable
    }

    public func cancelDownload() async {}
    public func removeLocalCopy() async {}
}

/// Why the model couldn't be delivered.
public enum SearchModelError: Error, Sendable, Hashable {
    /// This build bundles the model or has none; there is nothing to download.
    case notDownloadable
    /// The files don't match what the app expects.
    case rejected
    case network
}

extension SearchModelError: UserFacingError {
    public var userMessageKey: String {
        switch self {
        case .notDownloadable: "error.model.notDownloadable"
        case .rejected: "error.model.rejected"
        case .network: "error.model.network"
        }
    }
}

/// Owns the search model on the device: asks to download it, loads it, and tells everyone where it stands.
///
/// It is the engine's ``SearchEmbedding``. Nothing is downloaded until ``startDownload(allowCellular:)`` is called
/// after the user agrees, and cellular data is never used without the user's say.
public actor SearchModelAssets: SearchEmbedding {
    /// What starting a download did.
    public enum Start: Sendable, Hashable {
        /// The download began.
        case started
        /// The device is on cellular: ask the user, then call again with `allowCellular: true`, or ``waitForWiFi()``.
        case needsCellularConsent
        /// There isn't room.
        case noStorage
        /// The model is already on the device.
        case alreadyAvailable
    }

    /// Builds the embedder from the verified folder.
    ///
    /// Tests pass a fake.
    public typealias Loader = @Sendable (SearchModelFiles, URL) async throws -> any Embedder

    private let backend: any SearchModelBackend
    private let network: any NetworkConditions
    private let storage: any StorageSpace
    private let compiledDirectory: URL
    private let expectedSHA256: String?
    private let loader: Loader
    private let logger = Logger(subsystem: "dev.ibuddy", category: "search-model")

    private var current: SearchModelState = .notDownloaded
    private var files: SearchModelFiles?
    private var embedderInstance: (any Embedder)?
    private var loadTask: Task<Void, Never>?
    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var downloadTask: Task<Void, Never>?
    private var wifiWatcher: Task<Void, Never>?
    private var listeners: [UUID: AsyncStream<SearchModelState>.Continuation] = [:]
    private var checkedLocal = false

    /// Creates the manager.
    ///
    /// - Parameters:
    ///   - backend: Downloads and locates the model files.
    ///   - network: What the network is like, to hold a download back on a metered connection.
    ///   - storage: How much space the device has left.
    ///   - compiledDirectory: Where the compiled model is kept between launches.
    ///   - expectedSHA256: The hash of the folder the app was built to expect. `nil` in development builds, which
    ///     check the files only against the folder's own manifest.
    ///   - loader: Compiles, loads and checks the embedder. Defaults to ``GemmaEmbedder``.
    public init(
        backend: any SearchModelBackend, network: any NetworkConditions = SystemNetworkConditions(),
        storage: any StorageSpace, compiledDirectory: URL, expectedSHA256: String? = nil,
        loader: @escaping Loader = { files, compiled in
            try await GemmaEmbedder.load(files: files, compiledDirectory: compiled)
        }
    ) {
        self.backend = backend
        self.network = network
        self.storage = storage
        self.compiledDirectory = compiledDirectory
        self.expectedSHA256 = expectedSHA256
        self.loader = loader
    }

    // MARK: SearchEmbedding

    public func state() async -> SearchModelState {
        await checkLocalCopy()
        return current
    }

    public func embedder(within deadline: Duration?) async -> (any Embedder)? {
        await checkLocalCopy()
        if let embedderInstance { return embedderInstance }
        guard files != nil, current != .cannotRun else { return nil }
        startLoading()
        await waitForLoad(upTo: deadline)
        return embedderInstance
    }

    /// Waits until the load that is running finishes, or `deadline` passes, whichever comes first.
    ///
    /// The load goes on.
    private func waitForLoad(upTo deadline: Duration?) async {
        guard loadTask != nil else { return }
        let id = UUID()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            loadWaiters[id] = continuation
            if let deadline {
                Task {
                    try? await Task.sleep(for: deadline)
                    self.resumeWaiter(id)
                }
            }
        }
    }

    private func resumeWaiter(_ id: UUID) { loadWaiters.removeValue(forKey: id)?.resume() }

    private func resumeAllWaiters() {
        let waiting = loadWaiters
        loadWaiters = [:]
        for continuation in waiting.values { continuation.resume() }
    }

    public nonisolated func stateUpdates() -> AsyncStream<SearchModelState> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: SearchModelState.self, bufferingPolicy: .bufferingNewest(8))
        let id = UUID()
        Task { await self.addListener(id, continuation) }
        continuation.onTermination = { _ in Task { await self.removeListener(id) } }
        return stream
    }

    private func addListener(_ id: UUID, _ continuation: AsyncStream<SearchModelState>.Continuation) async {
        await checkLocalCopy()
        listeners[id] = continuation
        continuation.yield(current)
    }

    private func removeListener(_ id: UUID) { listeners[id] = nil }

    private func set(_ state: SearchModelState) {
        guard state != current else { return }
        current = state
        for continuation in listeners.values { continuation.yield(state) }
    }

    // MARK: Local copy

    /// Looks for the model on the device once, and adopts it when it passes its checks.
    private func checkLocalCopy() async {
        guard !checkedLocal else { return }
        checkedLocal = true
        guard let folder = await backend.localFolder() else { return }
        await adopt(folder)
    }

    private func adopt(_ folder: URL) async {
        do {
            files = try SearchModelFiles(directory: folder, expectedSHA256: expectedSHA256)
            set(.loading)
        } catch {
            logger.error("The search model files were rejected: \(String(describing: error), privacy: .public)")
            await backend.removeLocalCopy()
            files = nil
            set(.downloadFailed)
        }
    }

    /// Starts loading in the background, once.
    ///
    /// The result is ``state()`` and ``embedder(within:)``.
    public func prepare() async {
        await checkLocalCopy()
        guard files != nil, embedderInstance == nil, current != .cannotRun else { return }
        startLoading()
    }

    private func startLoading() {
        guard loadTask == nil, let files, embedderInstance == nil else { return }
        set(GemmaEmbedder.isCompiled(files: files, compiledDirectory: compiledDirectory) ? .loading : .preparing)
        loadTask = Task { [loader, compiledDirectory] in
            do {
                let embedder = try await loader(files, compiledDirectory)
                self.finishedLoading(embedder)
            } catch {
                self.failedLoading(error)
            }
        }
    }

    private func finishedLoading(_ embedder: any Embedder) {
        embedderInstance = embedder
        loadTask = nil
        set(.ready)
        resumeAllWaiters()
    }

    private func failedLoading(_ error: any Error) {
        logger.error("The search model failed its check: \(String(describing: error), privacy: .public)")
        loadTask = nil
        set(.cannotRun)
        resumeAllWaiters()
    }

    // MARK: Downloading

    /// How many bytes a download is, as far as the backend knows.
    ///
    /// Zero when the model is bundled.
    public func downloadSize() async -> Int64 { await backend.downloadSize() }

    /// Downloads the model, after the user agreed.
    public func startDownload(allowCellular: Bool) async -> Start {
        await checkLocalCopy()
        if files != nil { return .alreadyAvailable }
        if downloadTask != nil { return .started }
        let size = await backend.downloadSize()
        if size > 0, storage.availableBytes() < size + size / 4 {
            set(.noStorage)
            return .noStorage
        }
        if !allowCellular, await network.isExpensive() {
            return .needsCellularConsent
        }
        beginDownload(total: size)
        return .started
    }

    /// The user chose to wait for Wi-Fi: the download starts when the connection stops being expensive.
    public func waitForWiFi() async {
        guard files == nil, downloadTask == nil else { return }
        set(.waitingForWiFi)
        wifiWatcher?.cancel()
        wifiWatcher = Task { [network] in
            for await expensive in network.expensiveUpdates() where !expensive {
                let total = await self.backend.downloadSize()
                self.beginDownload(total: total)
                return
            }
        }
    }

    private func beginDownload(total: Int64) {
        wifiWatcher?.cancel()
        wifiWatcher = nil
        set(.downloading(receivedBytes: 0, totalBytes: total))
        downloadTask = Task { [backend] in
            do {
                let folder = try await backend.download { received, total in
                    Task { await self.progress(received, total) }
                }
                await self.finishedDownload(folder)
            } catch is CancellationError {
                self.cancelled()
            } catch {
                self.failedDownload(error)
            }
        }
    }

    private func progress(_ received: Int64, _ total: Int64) {
        guard downloadTask != nil else { return }
        set(.downloading(receivedBytes: received, totalBytes: total))
    }

    private func finishedDownload(_ folder: URL) async {
        downloadTask = nil
        await adopt(folder)
        if files != nil { startLoading() }
    }

    private func failedDownload(_ error: any Error) {
        downloadTask = nil
        logger.error("The search model download failed: \(String(describing: error), privacy: .public)")
        Task { await self.backend.removeLocalCopy() }
        set(.downloadFailed)
    }

    private func cancelled() {
        downloadTask = nil
        set(.notDownloaded)
    }

    /// Stops the download, or the wait for Wi-Fi.
    public func cancelDownload() async {
        wifiWatcher?.cancel()
        wifiWatcher = nil
        downloadTask?.cancel()
        await backend.cancelDownload()
        downloadTask = nil
        if files == nil { set(.notDownloaded) }
    }
}
