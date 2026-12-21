import Foundation
import IBuddyPluginSDK
import Synchronization

@testable import IBuddyServices

/// A deterministic embedder: each word becomes a hashed direction, so texts that share words are close.
struct FakeEmbedder: Embedder {
    let identifier = "fake-embedder"
    let dimensions = 64

    func embed(queries: [String]) async throws -> [[Float]] { queries.map(vector) }

    func embed(documents: [(title: String, text: String)]) async throws -> [[Float]] {
        documents.map { vector($0.title + " " + $0.text) }
    }

    private func vector(_ text: String) -> [Float] {
        var values = [Float](repeating: 0, count: dimensions)
        for word in KnowledgeStore.tokens(text.lowercased()) {
            var hash: UInt64 = 1_469_598_103_934_665_603
            for byte in word.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
            values[Int(hash % UInt64(dimensions))] += 1
        }
        let norm = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norm > 0 ? values.map { $0 / norm } : values
    }
}

/// A search model that is whatever state the test sets.
final class FakeSearchModel: SearchEmbedding, Sendable {
    private let current = Mutex<SearchModelState>(.notDownloaded)

    init(_ state: SearchModelState = .notDownloaded) { current.withLock { $0 = state } }

    func set(_ state: SearchModelState) { current.withLock { $0 = state } }
    func state() async -> SearchModelState { current.withLock { $0 } }

    func embedder(within _: Duration?) async -> (any Embedder)? {
        current.withLock { $0 } == .ready ? FakeEmbedder() : nil
    }

    func stateUpdates() -> AsyncStream<SearchModelState> {
        AsyncStream { continuation in
            continuation.yield(current.withLock { $0 })
            continuation.finish()
        }
    }
}

/// A source whose documents the test edits.
actor MemorySource: KnowledgeSource {
    nonisolated let id: String
    nonisolated let name: String
    nonisolated let dataPolicy: DataPolicy
    nonisolated let trust: OutputTrust = .untrusted
    private var documents: [String: SourceDocument] = [:]

    init(id: String = "memory", name: String = "Memory", dataPolicy: DataPolicy = .unrestricted) {
        self.id = id
        self.name = name
        self.dataPolicy = dataPolicy
    }

    func put(
        _ id: String, title: String? = nil, format: String = "text", hash: String? = nil, blocks: [Block],
        metadata: [String: String] = [:]
    ) {
        let text = blocks.map(\.text).joined()
        documents[id] = SourceDocument(
            id: id, title: title ?? id, format: format, modified: Date(), contentHash: hash ?? String(text.hashValue),
            metadata: metadata, headerKeys: Array(metadata.keys.sorted()), blocks: blocks)
    }

    func put(_ id: String, title: String? = nil, text: String) {
        put(id, title: title, blocks: [Block(kind: .paragraph, text: text)])
    }

    func remove(_ id: String) { documents[id] = nil }

    func inventory() async throws -> [DocumentStamp] {
        documents.values.map {
            DocumentStamp(id: $0.id, size: $0.blocks.reduce(0) { $0 + $1.text.count }, modified: $0.modified)
        }
    }

    func load(_ documentID: String) async throws -> SourceDocument {
        guard let document = documents[documentID] else { throw SourceReadError.missing }
        return document
    }
}

func makeEngine(model: FakeSearchModel = FakeSearchModel()) -> (engine: KnowledgeEngine, directory: URL) {
    let directory = FileManager.default.temporaryDirectory.appending(path: "engine-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return (KnowledgeEngine(directory: directory, embedding: model), directory)
}
