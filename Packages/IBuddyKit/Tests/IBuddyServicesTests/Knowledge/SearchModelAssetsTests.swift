import CryptoKit
import Foundation
import IBuddyPluginSDK
import Synchronization
import Testing

@testable import IBuddyServices

/// A folder shaped like the model's, with tiny files, and a manifest that matches it.
private func makeModelFolder(tamper: Bool = false) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "fake-model-\(UUID().uuidString)")
    let package = folder.appending(path: "EmbeddingGemma2.mlpackage")
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    try Data("weights".utf8).write(to: package.appending(path: "weight.bin"))
    try Data("0\t3c70616d3e\n".utf8).write(to: folder.appending(path: "vocab.tsv"))
    try Data("".utf8).write(to: folder.appending(path: "merges.tsv"))
    try Data(#"{"query":"task: search result | query: ","document":"title: none | text: "}"#.utf8)
        .write(to: folder.appending(path: "prompts.json"))
    try Data(#"{"text":"probe","vector":[1,0]}"#.utf8).write(to: folder.appending(path: "probe.json"))
    let (hash, files) = try SearchModelFiles.treeHash(of: folder)
    let manifest = SearchModelManifest(
        model: "fake", license: "Apache-2.0", dimensions: 2,
        packages: [.init(file: "EmbeddingGemma2.mlpackage", lengths: [128])],
        special: .init(), bytes: 100, sha256: hash, files: files)
    try JSONEncoder().encode(manifest).write(to: folder.appending(path: "manifest.json"))
    if tamper { try Data("changed".utf8).write(to: package.appending(path: "weight.bin")) }
    return folder
}

/// Holds a load until the test lets it go, so no test depends on how long anything takes.
private final class Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() { (stream, continuation) = AsyncStream.makeStream(of: Void.self) }

    func open() { continuation.finish() }
    func wait() async { for await _ in stream {} }
}

private actor FakeBackend: SearchModelBackend {
    var folder: URL?
    var downloadFolder: URL?
    var size: Int64 = 273_000_000
    var downloads = 0
    var removed = 0
    var failWith: (any Error)?

    init(local: URL? = nil, downloadFolder: URL? = nil) {
        folder = local
        self.downloadFolder = downloadFolder
    }

    func localFolder() async -> URL? { folder }
    func downloadSize() async -> Int64 { size }

    func download(progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        downloads += 1
        if let failWith { throw failWith }
        progress(size / 2, size)
        try await Task.sleep(for: .milliseconds(100))
        guard let downloadFolder else { throw SearchModelError.notDownloadable }
        folder = downloadFolder
        return downloadFolder
    }

    func cancelDownload() async {}
    func removeLocalCopy() async {
        removed += 1
        folder = nil
    }

    func setSize(_ value: Int64) { size = value }
    func fail(_ error: any Error) { failWith = error }
}

private final class FakeNetwork: NetworkConditions, Sendable {
    private let expensive = Mutex(true)
    private let continuations = Mutex<[AsyncStream<Bool>.Continuation]>([])

    init(expensive: Bool) { self.expensive.withLock { $0 = expensive } }

    func isExpensive() async -> Bool { expensive.withLock { $0 } }

    func expensiveUpdates() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            continuation.yield(expensive.withLock { $0 })
            continuations.withLock { $0.append(continuation) }
        }
    }

    func set(expensive value: Bool) {
        expensive.withLock { $0 = value }
        for continuation in continuations.withLock({ $0 }) { continuation.yield(value) }
    }
}

private struct Space: StorageSpace {
    var bytes: Int64
    func availableBytes() -> Int64 { bytes }
}

private func makeAssets(
    backend: FakeBackend, network: FakeNetwork = FakeNetwork(expensive: false), space: Int64 = 10_000_000_000,
    expected: String? = nil, load: @escaping @Sendable () async throws -> Void = {}
) -> SearchModelAssets {
    SearchModelAssets(
        backend: backend, network: network, storage: Space(bytes: space),
        compiledDirectory: FileManager.default.temporaryDirectory.appending(path: "compiled-\(UUID().uuidString)"),
        expectedSHA256: expected,
        loader: { _, _ in
            try await load()
            return FakeEmbedder()
        })
}

/// Waits until `assets` reaches `state`.
///
/// It follows the state updates, which start with the current state, rather than polling against a clock: on a
/// busy machine, such as CI's few cores, other tests can hold the threads for longer than any fixed deadline. The
/// suite's time limit ends a test that never gets there.
private func wait(for state: SearchModelState, in assets: SearchModelAssets) async -> Bool {
    for await update in assets.stateUpdates() where update == state { return true }
    return false
}

@Suite("Search model delivery", .timeLimit(.minutes(1)))
struct SearchModelAssetsTests {
    @Test(
        "without the model, search is words-only and nothing is downloaded until the user agrees",
        .spec("knowledge/download-asks-first"))
    func missingModel() async {
        let backend = FakeBackend(downloadFolder: nil)
        let assets = makeAssets(backend: backend)
        #expect(await assets.state() == .notDownloaded)
        #expect(await assets.embedder(within: .milliseconds(10)) == nil)
        #expect(await backend.downloads == 0)
    }

    @Test(
        "a download over cellular asks first, and starts only after the user allows it",
        .spec("knowledge/cellular-download-waits-for-permission"))
    func cellularAsks() async throws {
        let backend = FakeBackend(downloadFolder: try makeModelFolder())
        let assets = makeAssets(backend: backend, network: FakeNetwork(expensive: true))
        #expect(await assets.startDownload(allowCellular: false) == .needsCellularConsent)
        #expect(await backend.downloads == 0)
        #expect(await assets.state() == .notDownloaded)
        #expect(await assets.startDownload(allowCellular: true) == .started)
        #expect(await wait(for: .ready, in: assets))
        #expect(await assets.embedder(within: .seconds(1)) != nil)
        #expect(await backend.downloads == 1)
    }

    @Test(
        "waiting for Wi-Fi starts the download when the connection stops being expensive",
        .spec("knowledge/cellular-download-waits-for-permission"))
    func waitsForWiFi() async throws {
        let backend = FakeBackend(downloadFolder: try makeModelFolder())
        let network = FakeNetwork(expensive: true)
        let assets = makeAssets(backend: backend, network: network)
        await assets.waitForWiFi()
        #expect(await assets.state() == .waitingForWiFi)
        #expect(await backend.downloads == 0)
        network.set(expensive: false)
        #expect(await wait(for: .ready, in: assets))
        #expect(await backend.downloads == 1)
    }

    @Test("progress is reported while downloading")
    func progress() async throws {
        let backend = FakeBackend(downloadFolder: try makeModelFolder())
        let assets = makeAssets(backend: backend)
        let log = Mutex<[SearchModelState]>([])
        // The first state arrives once the listener is registered, so nothing the download reports is missed.
        let (remaining, first) = AsyncStream.makeStream(of: Void.self)
        let updates = Task {
            var announced = false
            for await state in assets.stateUpdates() {
                log.withLock { $0.append(state) }
                if !announced {
                    announced = true
                    first.finish()
                }
                if state == .ready { break }
            }
        }
        for await _ in remaining {}
        _ = await assets.startDownload(allowCellular: false)
        await updates.value
        let seen = log.withLock { $0 }
        #expect(seen.contains(.downloading(receivedBytes: 136_500_000, totalBytes: 273_000_000)))
        #expect(seen.last == .ready)
    }

    @Test("files that don't match what the app expects are rejected and deleted", .spec("knowledge/download-fails"))
    func rejectedDownload() async throws {
        let folder = try makeModelFolder()
        let backend = FakeBackend(downloadFolder: folder)
        let assets = makeAssets(backend: backend, expected: String(repeating: "a", count: 64))
        #expect(await assets.startDownload(allowCellular: false) == .started)
        #expect(await wait(for: .downloadFailed, in: assets))
        #expect(await backend.removed >= 1)
        #expect(await backend.localFolder() == nil)
        #expect(await assets.embedder(within: .milliseconds(10)) == nil, "search keeps working by words")
    }

    @Test(
        "a download that stops on a network error says it failed and offers to try again",
        .spec("knowledge/download-fails"))
    func networkFailure() async throws {
        let backend = FakeBackend(downloadFolder: try makeModelFolder())
        await backend.fail(SearchModelError.network)
        let assets = makeAssets(backend: backend)
        _ = await assets.startDownload(allowCellular: false)
        #expect(await wait(for: .downloadFailed, in: assets))
        await backend.clearFailure()
        #expect(await assets.startDownload(allowCellular: false) == .started)
        #expect(await wait(for: .ready, in: assets))
    }

    @Test("without room for the model the state says so", .spec("knowledge/not-enough-storage"))
    func noStorage() async throws {
        let backend = FakeBackend(downloadFolder: try makeModelFolder())
        let assets = makeAssets(backend: backend, space: 100_000_000)
        #expect(await assets.startDownload(allowCellular: false) == .noStorage)
        #expect(await assets.state() == .noStorage)
        #expect(await backend.downloads == 0)
    }

    @Test("a model that fails its check can't run, and search stays words-only", .spec("knowledge/model-can-t-run"))
    func cannotRun() async throws {
        let backend = FakeBackend(local: try makeModelFolder())
        let assets = makeAssets(backend: backend, load: { throw EmbedderError.selfCheckFailed })
        #expect(await assets.embedder(within: nil) == nil)
        #expect(await assets.state() == .cannotRun)
    }

    @Test("a bundled model loads without any download")
    func bundledModel() async throws {
        let backend = FakeBackend(local: try makeModelFolder())
        let assets = makeAssets(backend: backend)
        #expect(await assets.embedder(within: nil) != nil)
        #expect(await assets.state() == .ready)
        #expect(await backend.downloads == 0)
    }

    @Test("a slow load returns words-only after the deadline and finishes in the background")
    func loadDeadline() async throws {
        let backend = FakeBackend(local: try makeModelFolder())
        let gate = Gate()
        let assets = makeAssets(backend: backend, load: { await gate.wait() })
        #expect(await assets.embedder(within: .milliseconds(50)) == nil, "The load is held, so the deadline passes")
        gate.open()
        #expect(await wait(for: .ready, in: assets))
        #expect(await assets.embedder(within: .milliseconds(50)) != nil)
    }
}

extension FakeBackend {
    fileprivate func clearFailure() { failWith = nil }
}
