import Foundation
import IBuddyPluginSDK
import Synchronization
import Testing

@testable import IBuddyServices

/// A flag a test flips while the engine is running.
private final class Flag: Sendable {
    private let value: Mutex<Bool>
    init(_ initial: Bool) { value = Mutex(initial) }
    var isSet: Bool { value.withLock { $0 } }
    func set(_ new: Bool) { value.withLock { $0 = new } }
}

/// The index is protected until the first unlock after a restart: before it, nothing may open it (ADR 0023).
@Suite("Protected data")
struct ProtectedDataTests {
    @Test(
        "with protected data unavailable, registering throws and opens no store",
        .spec("security/index-after-a-restart"))
    func registeringOpensNothing() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "locked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let unlocked = Flag(false)
        let engine = KnowledgeEngine(directory: directory, isProtectedDataAvailable: { unlocked.isSet })
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "The zebra flight")

        await #expect(throws: KnowledgeError.protectedDataUnavailable) { try await index.register(source) }
        #expect(
            try await index.search(SearchRequest(query: "zebra")).hits.isEmpty,
            "Nothing is registered, so nothing is read")
        #expect(
            !FileManager.default.fileExists(atPath: directory.appending(path: "knowledge").path), "No store was created"
        )
        #expect(await index.sourceIDs().isEmpty, "A source that couldn't be registered isn't known to the engine")

        // After the first unlock, trying again works.
        unlocked.set(true)
        try await index.register(source)
        await engine.waitForIdle()
        #expect(try await index.search(SearchRequest(query: "zebra")).hits.count == 1)
    }

    @Test("only a protection error counts as protected data being unavailable")
    func probeClassifiesErrors() {
        let protection: [any Error] = [
            CocoaError(.fileReadNoPermission), CocoaError(.fileWriteNoPermission), POSIXError(.EPERM),
            POSIXError(.EACCES),
            NSError(
                domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))]),
        ]
        for error in protection { #expect(ProtectedFilesProbe.isProtection(error), "\(error)") }
        let others: [any Error] = [
            POSIXError(.ENOSPC), CocoaError(.fileWriteOutOfSpace), CocoaError(.fileReadNoSuchFile), URLError(.timedOut),
        ]
        for error in others { #expect(!ProtectedFilesProbe.isProtection(error), "\(error)") }
        #expect(ProtectedFilesProbe.isMissing(CocoaError(.fileReadNoSuchFile)))
        #expect(!ProtectedFilesProbe.isMissing(POSIXError(.EACCES)))
    }

    @Test("the probe is available when its file can be made and read")
    func probeAvailable() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "probe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ProtectedFilesProbe(directory: directory)
        #expect(probe.isAvailable, "The first call makes the file")
        #expect(probe.isAvailable, "The second reads it")
    }
}

@Suite("Knowledge engine: access and disconnecting")
struct EngineAccessTests {
    /// A source whose folder can't be opened.
    private struct LostFolder: KnowledgeSource {
        var id: String { "lost" }
        var name: String { "Lost" }
        var dataPolicy: DataPolicy { .unrestricted }
        var trust: OutputTrust { .untrusted }
        func inventory() async throws -> [DocumentStamp] { throw FileAccessError.accessLost("lost") }
        func load(_: String) async throws -> SourceDocument { throw SourceReadError.missing }
    }

    @Test("a source whose folder can't be opened keeps saying so, and isn't shown as paused")
    func needsAccessIsKept() async throws {
        let (engine, directory) = makeEngine()
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = engine.index(for: "plugin.a")
        try await index.register(LostFolder())
        await engine.waitForIdle()
        #expect(await index.status(of: "lost")?.phase == .needsAccess)
        await engine.catchUp()
        #expect(await index.status(of: "lost")?.phase == .needsAccess)
    }

    @Test("disconnecting a plugin's last source deletes its database file")
    func lastSourceDeletesTheFile() async throws {
        let (engine, directory) = makeEngine()
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = engine.index(for: "plugin.a")
        for id in ["first", "second"] {
            let source = MemorySource(id: id)
            await source.put("a.md", text: "The zebra")
            try await index.register(source)
        }
        await engine.waitForIdle()
        let database = directory.appending(path: "knowledge").appending(
            path: KnowledgeEngine.folderName(for: "plugin.a")
        )
        .appending(path: "index.sqlite")
        #expect(FileManager.default.fileExists(atPath: database.path))

        try await index.unregister(sourceID: "first")
        #expect(FileManager.default.fileExists(atPath: database.path), "One source is left")
        try await index.unregister(sourceID: "second")
        #expect(!FileManager.default.fileExists(atPath: database.path), "Nothing of the owner stays on the device")
        #expect(!FileManager.default.fileExists(atPath: database.path + "-wal"))

        // The owner can connect again and starts from nothing.
        try await index.register(MemorySource(id: "third"))
        await engine.waitForIdle()
        #expect(try await index.search(SearchRequest(query: "zebra")).hits.isEmpty)
    }

    @Test("the counts in a source's status are refreshed when a run ends")
    func countsAreRefreshed() async throws {
        let (engine, directory) = makeEngine()
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "one")
        await source.put("b.md", text: "two")
        try await index.register(source)
        await engine.waitForIdle()
        #expect(await index.status(of: "notes")?.counts == ["text": 2])
        await source.put("c.pdf", format: "pdf", blocks: [Block(kind: .paragraph, text: "three")])
        try await index.reindex(sourceID: "notes")
        #expect(await index.status(of: "notes")?.counts == ["text": 2, "pdf": 1])
    }
}
