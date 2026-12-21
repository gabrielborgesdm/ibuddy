public import Foundation
internal import IBuddyAgent
internal import IBuddyPluginObsidian
internal import IBuddyPluginSDK
internal import IBuddyServices

/// Measures how well search finds the right note in the fixture vault, with the real search model and with words
/// only, and prints recall@5 for both.
///
/// It needs the model that `scripts/build-search-model.sh` writes to `Config/SearchModel`. Like the scenarios, it
/// is not a gate: it is read by a person, to see what meaning adds to words.
public struct RetrievalEval: Sendable {
    /// One question and the note that should be among the first five results.
    struct Case: Decodable, Sendable {
        let query: String
        let note: String
    }

    /// How one question went.
    public struct Row: Sendable {
        public let query: String
        public let note: String
        public let hybridRank: Int?
        public let wordsRank: Int?
    }

    private let vault: URL
    private let model: URL
    private let queries: URL

    public init(vault: URL, model: URL, queries: URL) {
        self.vault = vault
        self.model = model
        self.queries = queries
    }

    /// Runs every question and returns the rows, or throws why it couldn't run.
    public func run(progress: @Sendable (String) -> Void = { _ in }) async throws -> [Row] {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: queries))
        progress("Loading the search model…")
        let words = KnowledgeWorld(vault: vault)
        let scratch = FileManager.default.temporaryDirectory.appending(path: "ibuddy-retrieval-\(UUID().uuidString)")
        let assets = SearchModelAssets(
            backend: BundledSearchModel(folder: model), storage: SystemStorageSpace(directory: scratch),
            compiledDirectory: scratch.appending(path: "compiled"))
        await assets.prepare()
        let deadline = ContinuousClock.now + .seconds(600)
        while await assets.state() != .ready {
            let state = await assets.state()
            if state == .cannotRun || state == .notDownloaded {
                throw RetrievalError.modelUnavailable(model.path(percentEncoded: false))
            }
            guard ContinuousClock.now < deadline else {
                throw RetrievalError.modelUnavailable("it didn't load in time")
            }
            try await Task.sleep(for: .seconds(1))
        }
        let hybrid = KnowledgeWorld(vault: vault, embedding: assets)
        progress("Indexing the vault by words and by meaning…")
        for world in [words, hybrid] { try await connect(world) }
        var rows: [Row] = []
        for item in cases {
            rows.append(
                Row(
                    query: item.query, note: item.note, hybridRank: try await rank(of: item, in: hybrid),
                    wordsRank: try await rank(of: item, in: words)))
        }
        return rows
    }

    private func connect(_ world: KnowledgeWorld) async throws {
        let catalog = PluginCatalog(
            registrations: [PluginRegistration(ObsidianPlugin.self)],
            makeContext: { manifest, _ in
                EvalPluginContext(
                    pluginID: manifest.id, knowledge: world.engine.index(for: manifest.id),
                    files: world.files(for: manifest.id))
            })
        await world.connect(catalog)
    }

    /// The 1-based place of the expected note among the first five results, or `nil` when it isn't there.
    private func rank(of item: Case, in world: KnowledgeWorld) async throws -> Int? {
        let results = try await world.engine.index(for: ObsidianPlugin.manifest.id)
            .search(SearchRequest(query: item.query, limit: 5))
        var seen: [String] = []
        for hit in results.hits where !seen.contains(hit.documentID) { seen.append(hit.documentID) }
        return seen.firstIndex { $0.localizedStandardContains(item.note) }.map { $0 + 1 }
    }

    /// The report: one line per question, then recall@5 and the mean reciprocal rank of each way of searching.
    public static func report(_ rows: [Row]) -> String {
        func mark(_ rank: Int?) -> String { rank.map { "#\($0)" } ?? "miss" }
        var lines = rows.map {
            "\(mark($0.hybridRank).padding(toLength: 6, withPad: " ", startingAt: 0))\(mark($0.wordsRank).padding(toLength: 6, withPad: " ", startingAt: 0))\($0.note): \($0.query)"
        }
        lines.insert("meaning+words | words only | note: question", at: 0)
        func recall(_ ranks: [Int?]) -> Double { Double(ranks.compactMap { $0 }.count) / Double(max(ranks.count, 1)) }
        func mrr(_ ranks: [Int?]) -> Double {
            ranks.map { $0.map { 1 / Double($0) } ?? 0 }.reduce(0, +) / Double(max(ranks.count, 1))
        }
        let hybrid = rows.map(\.hybridRank)
        let words = rows.map(\.wordsRank)
        lines.append("")
        lines.append(String(format: "recall@5  meaning+words %.2f   words only %.2f", recall(hybrid), recall(words)))
        lines.append(String(format: "MRR       meaning+words %.2f   words only %.2f", mrr(hybrid), mrr(words)))
        return lines.joined(separator: "\n")
    }
}

/// Why the retrieval eval couldn't run.
public enum RetrievalError: Error, CustomStringConvertible {
    case modelUnavailable(String)

    public var description: String {
        switch self {
        case .modelUnavailable(let reason):
            "The search model isn't available (\(reason)). Run scripts/build-search-model.sh first."
        }
    }
}
