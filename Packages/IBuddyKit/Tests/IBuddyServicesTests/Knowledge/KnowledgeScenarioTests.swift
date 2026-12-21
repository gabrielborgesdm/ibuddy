import Foundation
import IBuddyPluginSDK
import Synchronization
import Testing

@testable import IBuddyServices

/// The `knowledge/*` scenarios that need the engine and a fake source.
@Suite("Knowledge scenarios")
struct KnowledgeScenarioTests {
    @Test(.spec("knowledge/table-returned-whole"))
    func tableReturnedWhole() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        let rows = (1...12).map { "| thing \($0) | \($0 * 10) |" }
        await source.put(
            "budget.md", title: "Trip budget",
            blocks: [
                Block(kind: .heading, text: "Costs", level: 2),
                Block(kind: .table, text: (["| item | cost |", "| --- | --- |"] + rows).joined(separator: "\n")),
            ])
        await source.put("other.md", text: "Pasta recipes and tomato sauce.")
        try await index.register(source)
        await engine.waitForIdle()

        let hit = try #require(try await index.search(SearchRequest(query: "thing 7")).hits.first)

        #expect(hit.documentID == "budget.md" && hit.title == "Trip budget" && hit.headingPath == ["Costs"])
        #expect(hit.blockKind == .table)
        #expect(
            hit.excerpt.contains("| item | cost |") && hit.excerpt.contains("| thing 1 |")
                && hit.excerpt.contains("| thing 12 |"))
    }

    @Test(.spec("knowledge/search-while-the-model-downloads"))
    func searchWhileTheModelDownloads() async throws {
        let model = FakeSearchModel(.downloading(receivedBytes: 100_000_000, totalBytes: 273_000_000))
        let (engine, _) = makeEngine(model: model)
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("trip.md", text: "The return flight is on 14 March.")
        try await index.register(source)
        await engine.waitForIdle()

        let results = try await index.search(SearchRequest(query: "return flight"))

        #expect(
            results.hits.map(\.documentID) == ["trip.md"] && results.hits.allSatisfy { !$0.semantic },
            "Matched by words")
        #expect(results.wordsOnlyReason == .modelDownloading)
        #expect(results.wordsOnlyReason?.message == "the search model is still downloading")
    }

    @Test(.spec("knowledge/index-stays-current"))
    func indexStaysCurrent() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("trip.md", text: "The return flight is on 14 March.")
        try await index.register(source)
        await engine.waitForIdle()

        // The user edits the note in Obsidian and comes back: the app becoming active catches the index up.
        await source.put("trip.md", text: "The return flight is on 21 March, from Porto.")
        await engine.catchUp()

        #expect(try await index.search(SearchRequest(query: "from Porto")).hits.count == 1)
        #expect(try await index.search(SearchRequest(query: "14 March")).hits.isEmpty)
    }

    /// The protection classes the engine asked for, and for which folders.
    private final class Requests: @unchecked Sendable {  // SAFETY: `asked` is only touched under `lock`.
        private let lock = NSLock()
        private var asked: [(folder: URL, kind: FileProtectionType)] = []
        func add(_ folder: URL, _ kind: FileProtectionType) {
            lock.withLock { asked.append((folder, kind)) }
        }
        var all: [(folder: URL, kind: FileProtectionType)] { lock.withLock { asked } }
    }

    @Test(.spec("knowledge/indexing-while-the-phone-is-locked"))
    func indexingWhileLocked() async throws {
        // After the first unlock the protected data stays readable while the phone is locked again: the probe
        // keeps saying yes, and the background task reads and writes the index.
        let directory = FileManager.default.temporaryDirectory.appending(path: "engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let requests = Requests()
        let engine = KnowledgeEngine(
            directory: directory, embedding: FakeSearchModel(), isProtectedDataAvailable: { true },
            protect: { requests.add($0, $1) })
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "Original text about giraffes.")
        try await index.register(source)
        await engine.waitForIdle()

        // The phone is locked again: the probe still says the data is readable, as it does after the first unlock.
        await source.put("a.md", text: "Rewritten text about penguins now.")
        await engine.catchUp()

        #expect(try await index.search(SearchRequest(query: "penguins")).hits.count == 1)
        // The class asked for is "until the first unlock", on every platform, not "while unlocked".
        let asked = requests.all
        #expect(asked.count == 1 && asked.first?.kind == .completeUntilFirstUserAuthentication)
        #expect(asked.first?.folder.path.hasPrefix(directory.appending(path: "knowledge").path) == true)

        // Before the first unlock after a restart the index isn't opened at all.
        let restarted = KnowledgeEngine(
            directory: directory, embedding: FakeSearchModel(), isProtectedDataAvailable: { false },
            protect: { requests.add($0, $1) })
        await #expect(throws: KnowledgeError.protectedDataUnavailable) {
            try await restarted.index(for: "plugin.a").register(MemorySource(id: "notes"))
        }
        #expect(requests.all.count == 1, "No folder was touched while the data was unavailable")
    }

    /// A source whose second document holds the indexer until the test lets it go.
    private actor Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var isOpen = false
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { continuation = $0 }
        }
        func open() {
            isOpen = true
            continuation?.resume()
            continuation = nil
        }
    }

    private struct SlowSource: KnowledgeSource {
        let gate: Gate
        var id: String { "slow" }
        var name: String { "Slow" }
        var dataPolicy: DataPolicy { .unrestricted }
        var trust: OutputTrust { .untrusted }
        func inventory() async throws -> [DocumentStamp] {
            [
                DocumentStamp(id: "a.md", size: 10, modified: .distantPast),
                DocumentStamp(id: "b.md", size: 10, modified: .distantPast),
            ]
        }
        func load(_ documentID: String) async throws -> SourceDocument {
            if documentID == "b.md" { await gate.wait() }
            return SourceDocument(
                id: documentID, title: documentID, format: "markdown", modified: .distantPast, contentHash: documentID,
                blocks: [Block(kind: .paragraph, text: "The \(documentID) note is about giraffes.")])
        }
    }

    @Test(.spec("knowledge/indexing-progress"))
    func searchWorksWhileIndexing() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let gate = Gate()
        try await index.register(SlowSource(gate: gate))

        // The first file is in the index and the second is being read.
        var status = await index.status(of: "slow")
        for _ in 0..<500 where status?.filesDone ?? 0 < 1 {
            try await Task.sleep(for: .milliseconds(10))
            status = await index.status(of: "slow")
        }
        #expect(status?.phase == .indexing && status?.filesDone == 1 && status?.filesTotal == 2)
        let results = try await index.search(SearchRequest(query: "giraffes"))
        #expect(results.hits.map(\.documentID) == ["a.md"], "Search already works by words")

        await gate.open()
        await engine.waitForIdle()
        #expect(await index.status(of: "slow")?.phase == .idle)
    }

    /// A source whose second file is in iCloud until it arrives.
    private final class Cloud: Sendable {
        let arrived = Mutex(false)
        let requested = Mutex<[String]>([])
    }

    private struct CloudSource: KnowledgeSource {
        let cloud: Cloud
        var id: String { "cloud" }
        var name: String { "Cloud" }
        var dataPolicy: DataPolicy { .unrestricted }
        var trust: OutputTrust { .untrusted }
        func inventory() async throws -> [DocumentStamp] {
            [
                DocumentStamp(id: "a.md", size: 10, modified: .distantPast),
                DocumentStamp(id: "b.md", size: 10, modified: .distantPast),
            ]
        }
        func requestDownload(_ documentID: String) async { cloud.requested.withLock { $0.append(documentID) } }
        func load(_ documentID: String) async throws -> SourceDocument {
            if documentID == "b.md", !cloud.arrived.withLock({ $0 }) { throw SourceReadError.inCloud }
            return SourceDocument(
                id: documentID, title: documentID, format: "markdown", modified: .distantPast, contentHash: documentID,
                blocks: [Block(kind: .paragraph, text: "The \(documentID) note mentions zebras.")])
        }
    }

    @Test(.spec("knowledge/files-still-in-icloud"))
    func filesInICloudAreIndexedWhenTheyArrive() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let cloud = Cloud()
        let source = CloudSource(cloud: cloud)
        try await index.register(source)
        await engine.waitForIdle()

        #expect(await index.status(of: "cloud")?.inCloud == 1)
        #expect(try await index.search(SearchRequest(query: "zebras")).hits.map(\.documentID) == ["a.md"])

        cloud.arrived.withLock { $0 = true }
        await engine.catchUp()

        #expect(await index.status(of: "cloud")?.inCloud == 0)
        #expect(Set(try await index.search(SearchRequest(query: "zebras")).hits.map(\.documentID)) == ["a.md", "b.md"])
        #expect(cloud.requested.withLock { $0.contains("b.md") }, "iCloud was asked for the file")
    }
}
