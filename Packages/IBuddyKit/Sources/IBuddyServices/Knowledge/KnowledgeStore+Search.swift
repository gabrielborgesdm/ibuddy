internal import Foundation
internal import IBuddyPluginSDK

extension KnowledgeStore {
    // MARK: Words

    /// The runs of letters, numbers and marks in `query`, without repeats.
    ///
    /// No language is assumed.
    static func tokens(_ query: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for character in query {
            let isWord =
                character.isLetter || character.isNumber
                || character.unicodeScalars.allSatisfy {
                    [.nonspacingMark, .spacingMark, .enclosingMark].contains($0.properties.generalCategory)
                }
            if isWord {
                current.append(character)
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        var seen = Set<String>()
        return tokens.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func matchExpression(_ tokens: [String]) -> String {
        tokens.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " OR ")
    }

    private func rankedIDs(table: String, match: String, limit: Int) -> [Int] {
        guard
            let statement = try? database.prepare(
                "SELECT rowid FROM \(table) WHERE \(table) MATCH ? ORDER BY bm25(\(table)) LIMIT ?"),
            let ids = try? statement.rows([.text(match), .int(limit)], { _, row in row.int(0) })
        else { return [] }
        return ids
    }

    private func likeIDs(_ query: String, limit: Int) -> [Int] {
        let escaped = query.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let pattern = "%\(escaped)%"
        guard
            let statement = try? database.prepare(
                "SELECT id FROM chunks WHERE text LIKE ? ESCAPE '\\' OR header LIKE ? ESCAPE '\\' LIMIT ?"),
            let ids = try? statement.rows([.text(pattern), .text(pattern), .int(limit)], { _, row in row.int(0) })
        else { return [] }
        return ids
    }

    /// The share of passages whose word index holds `token`.
    private func documentFrequency(_ token: String, total: Int) -> Double {
        let folded = token.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        guard total > 0,
            let rows = try? database.prepare("SELECT doc FROM fts_word_v WHERE term = ?")
                .rows([.text(folded)], { _, row in row.int(0) }),
            let count = rows.first
        else { return 0 }
        return Double(count) / Double(total)
    }

    /// Passage ids ranked by words: one list for whole words and one for parts of words.
    ///
    /// A query under 3 characters uses `LIKE`. Words that occur in more than `documentFrequencyCutoff` of all passages
    /// are ignored.
    func keywordLists(_ query: String, limit: Int, documentFrequencyCutoff: Double) throws -> [[Int]] {
        var tokens = Self.tokens(query)
        guard !tokens.isEmpty else { return [] }
        let total = try chunkCount()
        let kept = tokens.filter { documentFrequency($0, total: total) <= documentFrequencyCutoff }
        if !kept.isEmpty { tokens = kept }
        let compact = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if compact.count < 3 { return [likeIDs(compact, limit: limit)] }
        var lists = [rankedIDs(table: "fts_word", match: Self.matchExpression(tokens), limit: limit)]
        let long = tokens.filter { $0.unicodeScalars.count >= 3 }
        if !long.isEmpty { lists.append(rankedIDs(table: "fts_tri", match: Self.matchExpression(long), limit: limit)) }
        return lists
    }

    // MARK: Filters and rows

    /// The passage ids a filter allows, or `nil` when it allows all.
    func allowedChunkIDs(_ filter: StoreFilter) throws -> Set<Int>? {
        guard !filter.isEmpty else { return nil }
        var clauses = ["1 = 1"]
        var values: [SQLiteValue] = []
        if let folder = filter.folder?.trimmingCharacters(in: CharacterSet(charactersIn: "/")), !folder.isEmpty {
            let escaped = folder.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            clauses.append("d.id LIKE ? ESCAPE '\\'")
            values.append(.text(escaped + "/%"))
        }
        if let from = filter.from {
            clauses.append("d.modified >= ?")
            values.append(.double(from.timeIntervalSince1970))
        }
        if let to = filter.to {
            clauses.append("d.modified <= ?")
            values.append(.double(to.timeIntervalSince1970))
        }
        if let kind = filter.blockKind {
            clauses.append("(',' || c.block_kinds || ',') LIKE ?")
            values.append(.text("%,\(kind.rawValue),%"))
        }
        let rows = try database.prepare(
            """
            SELECT c.id, d.metadata FROM chunks c
            JOIN documents d ON d.source_id = c.source_id AND d.id = c.doc_id
            WHERE \(clauses.joined(separator: " AND "))
            """
        ).rows(values) { _, row in (row.int(0), row.text(1)) }
        guard let tag = filter.tag?.trimmingCharacters(in: .whitespaces), !tag.isEmpty else {
            return Set(rows.map(\.0))
        }
        let wanted = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased()
        return Set(
            rows.filter { _, metadata in
                Self.decodeMetadata(metadata)["tags"].map { value in
                    value.split(whereSeparator: { $0 == "," || $0.isWhitespace }).contains {
                        $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased() == wanted
                    }
                } ?? false
            }.map(\.0))
    }

    /// The passages with these ids, with their documents.
    func chunks(ids: [Int]) throws -> [Int: StoredChunk] {
        guard !ids.isEmpty else { return [:] }
        let marks = ids.map { _ in "?" }.joined(separator: ",")
        let rows = try database.prepare(
            """
            SELECT c.id, c.source_id, c.doc_id, d.title, d.format, c.heading_path, c.header, c.text, c.block_kind,
                   c.line_start, c.line_end, c.page, d.modified, d.metadata
            FROM chunks c JOIN documents d ON d.source_id = c.source_id AND d.id = c.doc_id
            WHERE c.id IN (\(marks))
            """
        ).rows(ids.map(SQLiteValue.int)) { _, row in
            StoredChunk(
                id: row.int(0), sourceID: row.text(1), documentID: row.text(2), title: row.text(3),
                format: row.text(4), headingPath: Self.decode(row.text(5)), header: row.text(6), text: row.text(7),
                blockKind: BlockKind(rawValue: row.text(8)) ?? .paragraph,
                location: Location(
                    lineStart: row.isNull(9) ? nil : row.int(9), lineEnd: row.isNull(10) ? nil : row.int(10),
                    page: row.isNull(11) ? nil : row.int(11)),
                modified: Date(timeIntervalSince1970: row.double(12)), metadata: Self.decodeMetadata(row.text(13)))
        }
        return Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Encoding

    static func encode(_ path: [String]) -> String {
        (try? JSONEncoder().encode(path)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "[]"
    }

    static func decode(_ text: String) -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(text.utf8))) ?? []
    }

    static func decodeMetadata(_ text: String) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(text.utf8))) ?? [:]
    }
}
