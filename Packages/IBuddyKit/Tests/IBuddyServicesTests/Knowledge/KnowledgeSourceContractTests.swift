import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

/// `KnowledgeSourceContract` on the sources the engine tests use, over a temporary copy of the fixture vault.
@Suite("Knowledge source contract")
struct KnowledgeSourceContractTests {
    static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Evals/fixtures/vault", directoryHint: .isDirectory)

    /// A copy of the fixture, which the test may do anything to.
    static func copyOfFixture() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "contract-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: fixture, to: folder)
        return folder
    }

    @Test("a plain folder source follows the contract")
    func plainFolder() async throws {
        let folder = try Self.copyOfFixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        await KnowledgeSourceContract.verify(PlainFolderSource(folder: folder), minimumDocuments: 10)
    }

    @Test("an in-memory source follows the contract")
    func memory() async {
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "The zebra flight leaves on Tuesday")
        await source.put("Trips/b.md", text: "Packing list")
        await KnowledgeSourceContract.verify(source, minimumDocuments: 2)
    }

    /// A source that breaks the rules: ids repeat, one leaves the source, and a missing document is a different error.
    private struct BrokenSource: KnowledgeSource {
        var id: String { "broken" }
        var name: String { "Broken" }
        var dataPolicy: DataPolicy { .unrestricted }
        var trust: OutputTrust { .untrusted }

        func inventory() async throws -> [DocumentStamp] {
            [
                DocumentStamp(id: "a.md", size: 1, modified: .now), DocumentStamp(id: "a.md", size: 1, modified: .now),
                DocumentStamp(id: "../secret.md", size: 1, modified: .now),
            ]
        }

        func load(_: String) async throws -> SourceDocument { throw CocoaError(.fileReadUnknown) }
    }

    @Test("the contract fails a source that breaks the rules")
    func contractCanFail() async {
        await withKnownIssue { await KnowledgeSourceContract.verify(BrokenSource()) }
    }
}
