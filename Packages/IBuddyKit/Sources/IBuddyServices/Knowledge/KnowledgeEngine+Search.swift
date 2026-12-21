internal import Foundation
public import IBuddyPluginSDK

/// Search: vector first, keywords at a low weight, fused by reciprocal rank fusion.
extension KnowledgeEngine {
    /// Tuning from the spike (ADR 0023).
    enum Tuning {
        static let keywordWeight = 0.25
        static let reciprocalRankConstant = 60.0
        static let documentFrequencyCutoff = 0.15
        static let candidates = 50
        static let excerptLimit = 1_200
        static let wholeBlockLimit = 4_000
    }

    /// What the search model made of a query, and why it didn't when it didn't.
    struct QueryMeaning {
        var vector: [Float]?
        var embedderID = ""
        var reason: WordsOnlyReason?
    }

    /// The query as a vector, when the model is ready and loads in time.
    private func meaning(of query: String, ownedSources: Set<String>) async -> QueryMeaning {
        var meaning = QueryMeaning()
        if let embedder = await embedding.embedder(within: searchLoadDeadline) {
            if let vector = try? await embedder.embed(queries: [query]).first {
                meaning.vector = vector
                meaning.embedderID = embedder.identifier
            } else {
                meaning.reason = .modelCannotRun
            }
        } else {
            meaning.reason = Self.reason(for: await embedding.state())
        }
        if meaning.vector != nil, let adding = ownedSources.first(where: { runtimes[$0]?.phase == .addingMeaning }) {
            let runtime = runtimes[adding] ?? Runtime()
            meaning.reason = .indexing(done: runtime.done, total: runtime.total)
        }
        return meaning
    }

    func search(_ request: SearchRequest, owner: String) async throws -> SearchResults {
        let ownedSources = Set(entries.filter { $0.value.owner == owner }.keys)
        guard !ownedSources.isEmpty else { return SearchResults() }
        let store = try store(for: owner)
        let blocked = Set(ownedSources.filter { runtimes[$0]?.phase == .needsAccess })

        let meaning = await meaning(of: request.query, ownedSources: ownedSources)
        let (queryVector, embedderID, reason) = (meaning.vector, meaning.embedderID, meaning.reason)

        let filter = StoreFilter(
            folder: request.folder, tag: request.tag, from: request.from, to: request.to, blockKind: request.blockKind)
        let allowed = try store.allowedChunkIDs(filter)
        func permitted(_ ids: [Int]) -> [Int] { allowed.map { set in ids.filter(set.contains) } ?? ids }

        var keywordLists = try store.keywordLists(
            request.query, limit: Tuning.candidates * 4, documentFrequencyCutoff: Tuning.documentFrequencyCutoff
        ).map { Array(permitted($0).prefix(Tuning.candidates)) }
        keywordLists.removeAll { $0.isEmpty }
        var vectorList: [Int] = []
        if let queryVector {
            vectorList = try store.vectorRanking(
                embedder: embedderID, query: queryVector, limit: Tuning.candidates, allowed: allowed)
        }

        let fused = Self.fuse(keywordLists: keywordLists, vectorList: vectorList)
        let rows = try store.chunks(ids: fused.map(\.id))
        let perDocument = request.kind == .note ? 1 : 2
        var counts: [String: Int] = [:]
        var hits: [KnowledgeHit] = []
        for (id, _) in fused {
            guard let row = rows[id], ownedSources.contains(row.sourceID), !blocked.contains(row.sourceID),
                let entry = entries[row.sourceID]
            else { continue }
            let key = row.sourceID + "\u{1F}" + row.documentID
            if counts[key, default: 0] >= perDocument { continue }
            counts[key, default: 0] += 1
            let whole = row.blockKind == .table || row.blockKind == .task
            hits.append(
                KnowledgeHit(
                    sourceID: row.sourceID, documentID: row.documentID, title: row.title,
                    excerpt: String(row.text.prefix(whole ? Tuning.wholeBlockLimit : Tuning.excerptLimit)),
                    headingPath: row.headingPath, blockKind: row.blockKind, location: row.location,
                    dataPolicy: DataPolicy(cloudAllowed: entry.cloudAllowed), trust: entry.source.trust,
                    semantic: !vectorList.isEmpty))
            if hits.count >= max(request.limit, 1) { break }
        }
        return SearchResults(hits: hits, wordsOnlyReason: vectorList.isEmpty ? (reason ?? .modelLoading) : reason)
    }

    /// Reciprocal rank fusion: the vector list at weight 1, all keyword lists together at ``Tuning/keywordWeight``.
    static func fuse(keywordLists: [[Int]], vectorList: [Int]) -> [(id: Int, score: Double)] {
        var scores: [Int: Double] = [:]
        let keywordShare = Tuning.keywordWeight / Double(max(keywordLists.count, 1))
        for list in keywordLists {
            for (rank, id) in list.enumerated() {
                scores[id, default: 0] += keywordShare / (Tuning.reciprocalRankConstant + Double(rank + 1))
            }
        }
        for (rank, id) in vectorList.enumerated() {
            scores[id, default: 0] += 1 / (Tuning.reciprocalRankConstant + Double(rank + 1))
        }
        return scores.map { (id: $0.key, score: $0.value) }.sorted {
            $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id
        }
    }

    static func reason(for state: SearchModelState) -> WordsOnlyReason {
        switch state {
        case .notDownloaded, .waitingForWiFi, .downloadFailed, .noStorage: .modelNotDownloaded
        case .downloading, .preparing: .modelDownloading
        case .loading, .ready: .modelLoading
        case .cannotRun: .modelCannotRun
        }
    }
}
