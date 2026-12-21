internal import Accelerate
internal import Foundation
internal import IBuddyPluginSDK

/// A document as the index remembers it.
struct StoredDocument: Sendable, Hashable {
    var id: String
    var format: String
    var size: Int
    var modified: Date
    var contentHash: String
}

/// A passage and what a hit needs to know about its document and source.
struct StoredChunk: Sendable, Hashable {
    var id: Int
    var sourceID: String
    var documentID: String
    var title: String
    var format: String
    var headingPath: [String]
    var header: String
    var text: String
    var blockKind: BlockKind
    var location: Location
    var modified: Date
    var metadata: [String: String]
}

/// A passage waiting for its vector.
struct PendingEmbedding: Sendable {
    var id: Int
    var title: String
    var header: String
    var text: String

    /// What the model reads: the headings and properties the passage sits under, then the passage.
    ///
    /// The header is the title, the headings joined by `›`, and the properties after `·`. The title goes in the
    /// model's document prompt, so what follows it is written as plain lines.
    var textToEmbed: String {
        var context = header
        if context.hasPrefix(title) { context.removeFirst(title.count) }
        context = context.replacingOccurrences(of: " \u{203A} ", with: " > ")
            .replacingOccurrences(of: " \u{00B7} ", with: "\n")
        context = context.trimmingCharacters(in: CharacterSet(charactersIn: " >\n"))
        return context.isEmpty ? text : context + "\n" + text
    }
}

/// What a search may be limited to.
struct StoreFilter: Sendable {
    var folder: String?
    var tag: String?
    var from: Date?
    var to: Date?
    var blockKind: BlockKind?

    var isEmpty: Bool { folder == nil && tag == nil && from == nil && to == nil && blockKind == nil }
}

/// One SQLite file holding all the documents, passages, vectors and word indexes of one owner.
///
/// Tables: `sources`, `documents`, `chunks` (text, header, block kind, location and the vector as a `BLOB`),
/// two FTS5 tables over header and text (words ignoring accents, and trigrams that match parts of words in any
/// script), and a vocabulary view for document frequencies. Not thread safe: the engine uses it from one actor.
final class KnowledgeStore {
    /// Past this many passages the engine searches the first 256 dimensions of each vector.
    static let truncationThreshold = 20_000
    static let truncatedDimensions = 256

    let database: SQLiteDatabase
    private var matrix: Matrix?

    private struct Matrix {
        var embedder: String
        var dimensions: Int
        var ids: [Int]
        var data: [Float]
    }

    init(url: URL) throws {
        database = try SQLiteDatabase(url: url)
        try database.execute("PRAGMA journal_mode=WAL")
        // Deleted text is overwritten, not just unlinked, so a disconnected source leaves nothing to read.
        try database.execute("PRAGMA secure_delete=ON")
        try database.execute(
            """
            CREATE TABLE IF NOT EXISTS sources(
                id TEXT PRIMARY KEY, name TEXT NOT NULL, cloud_allowed INTEGER NOT NULL, indexed_at REAL);
            CREATE TABLE IF NOT EXISTS documents(
                source_id TEXT NOT NULL, id TEXT NOT NULL, format TEXT NOT NULL, title TEXT NOT NULL,
                modified REAL NOT NULL, size INTEGER NOT NULL, content_hash TEXT NOT NULL, metadata TEXT NOT NULL,
                PRIMARY KEY(source_id, id));
            CREATE TABLE IF NOT EXISTS chunks(
                id INTEGER PRIMARY KEY AUTOINCREMENT, source_id TEXT NOT NULL, doc_id TEXT NOT NULL,
                ordinal INTEGER NOT NULL, block_kind TEXT NOT NULL, block_kinds TEXT NOT NULL,
                heading_path TEXT NOT NULL, header TEXT NOT NULL, text TEXT NOT NULL, line_start INTEGER,
                line_end INTEGER, page INTEGER, embedder TEXT, vec BLOB);
            CREATE INDEX IF NOT EXISTS chunks_doc ON chunks(source_id, doc_id);
            CREATE TABLE IF NOT EXISTS unreadable(
                source_id TEXT NOT NULL, doc_id TEXT NOT NULL, reason TEXT NOT NULL, PRIMARY KEY(source_id, doc_id));
            CREATE VIRTUAL TABLE IF NOT EXISTS fts_word USING fts5(
                ctx, body, tokenize='unicode61 remove_diacritics 2');
            CREATE VIRTUAL TABLE IF NOT EXISTS fts_tri USING fts5(ctx, body, tokenize='trigram remove_diacritics 1');
            CREATE VIRTUAL TABLE IF NOT EXISTS fts_word_v USING fts5vocab(fts_word, 'row');
            """)
    }

    // MARK: Sources

    func upsertSource(id: String, name: String, cloudAllowed: Bool) throws {
        try database.prepare(
            """
            INSERT INTO sources(id, name, cloud_allowed) VALUES(?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name = excluded.name
            """
        ).run([.text(id), .text(name), .int(cloudAllowed ? 1 : 0)])
    }

    /// Whether cloud models may read the source: what the index stored, or `fallback` when it has never seen it.
    func cloudAllowed(sourceID: String, fallback: Bool) throws -> Bool {
        let rows = try database.prepare("SELECT cloud_allowed FROM sources WHERE id = ?")
            .rows([.text(sourceID)]) { _, row in row.int(0) == 1 }
        return rows.first ?? fallback
    }

    func setCloudAllowed(_ allowed: Bool, sourceID: String) throws {
        try database.prepare("UPDATE sources SET cloud_allowed = ? WHERE id = ?")
            .run([.int(allowed ? 1 : 0), .text(sourceID)])
    }

    func indexedAt(sourceID: String) throws -> Date? {
        let rows = try database.prepare("SELECT indexed_at FROM sources WHERE id = ?")
            .rows([.text(sourceID)]) { _, row in row.isNull(0) ? nil : Date(timeIntervalSince1970: row.double(0)) }
        return rows.first ?? nil
    }

    func setIndexedAt(_ date: Date, sourceID: String) throws {
        try database.prepare("UPDATE sources SET indexed_at = ? WHERE id = ?")
            .run([.double(date.timeIntervalSince1970), .text(sourceID)])
    }

    /// Deletes everything stored for the source.
    func deleteSource(_ sourceID: String) throws {
        try database.transaction {
            for table in ["fts_word", "fts_tri"] {
                try database.prepare("DELETE FROM \(table) WHERE rowid IN (SELECT id FROM chunks WHERE source_id = ?)")
                    .run([.text(sourceID)])
            }
            for table in ["chunks", "documents", "unreadable", "sources"] {
                try database.prepare("DELETE FROM \(table) WHERE \(table == "sources" ? "id" : "source_id") = ?")
                    .run([.text(sourceID)])
            }
        }
        matrix = nil
        // The write-ahead log still holds the deleted pages until it is folded into the file and cut.
        try database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func sourceCount() throws -> Int {
        try database.prepare("SELECT COUNT(*) FROM sources").rows { _, row in row.int(0) }.first ?? 0
    }

    // MARK: Documents

    func documents(sourceID: String) throws -> [String: StoredDocument] {
        let rows = try database.prepare(
            "SELECT id, format, size, modified, content_hash FROM documents WHERE source_id = ?"
        ).rows([.text(sourceID)]) { _, row in
            StoredDocument(
                id: row.text(0), format: row.text(1), size: row.int(2),
                modified: Date(timeIntervalSince1970: row.double(3)), contentHash: row.text(4))
        }
        return Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func counts(sourceID: String) throws -> [String: Int] {
        let rows = try database.prepare("SELECT format, COUNT(*) FROM documents WHERE source_id = ? GROUP BY format")
            .rows([.text(sourceID)]) { _, row in (row.text(0), row.int(1)) }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    func touchDocument(sourceID: String, id: String, size: Int, modified: Date) throws {
        try database.prepare("UPDATE documents SET size = ?, modified = ? WHERE source_id = ? AND id = ?")
            .run([.int(size), .double(modified.timeIntervalSince1970), .text(sourceID), .text(id)])
    }

    /// Stores a document and its passages, replacing what was there.
    func replaceDocument(sourceID: String, document: SourceDocument, size: Int, chunks: [Chunk]) throws {
        try database.transaction {
            try removeChunks(sourceID: sourceID, documentID: document.id)
            let metadata = (try? JSONEncoder().encode(document.metadata)).flatMap { String(bytes: $0, encoding: .utf8) }
            try database.prepare(
                "INSERT OR REPLACE INTO documents VALUES(?, ?, ?, ?, ?, ?, ?, ?)"
            ).run([
                .text(sourceID), .text(document.id), .text(document.format), .text(document.title),
                .double(document.modified.timeIntervalSince1970), .int(size), .text(document.contentHash),
                .text(metadata ?? "{}"),
            ])
            let insert = try database.prepare(
                """
                INSERT INTO chunks(source_id, doc_id, ordinal, block_kind, block_kinds, heading_path, header, text,
                                   line_start, line_end, page) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            let ftsWord = try database.prepare("INSERT INTO fts_word(rowid, ctx, body) VALUES(?, ?, ?)")
            let ftsTri = try database.prepare("INSERT INTO fts_tri(rowid, ctx, body) VALUES(?, ?, ?)")
            for chunk in chunks {
                try insert.run([
                    .text(sourceID), .text(chunk.documentID), .int(chunk.ordinal), .text(chunk.blockKind.rawValue),
                    .text(chunk.blockKinds.map(\.rawValue).joined(separator: ",")),
                    .text(Self.encode(chunk.headingPath)),
                    .text(chunk.header), .text(chunk.text), chunk.location.lineStart.map(SQLiteValue.int) ?? .null,
                    chunk.location.lineEnd.map(SQLiteValue.int) ?? .null,
                    chunk.location.page.map(SQLiteValue.int) ?? .null,
                ])
                let rowID = Int(database.lastInsertRowID)
                for statement in [ftsWord, ftsTri] {
                    try statement.run([.int(rowID), .text(chunk.header), .text(chunk.text)])
                }
            }
        }
        matrix = nil
    }

    func deleteDocument(sourceID: String, id: String) throws {
        try database.transaction {
            try removeChunks(sourceID: sourceID, documentID: id)
            try database.prepare("DELETE FROM documents WHERE source_id = ? AND id = ?")
                .run([.text(sourceID), .text(id)])
        }
        matrix = nil
    }

    private func removeChunks(sourceID: String, documentID: String) throws {
        for table in ["fts_word", "fts_tri"] {
            try database.prepare(
                "DELETE FROM \(table) WHERE rowid IN (SELECT id FROM chunks WHERE source_id = ? AND doc_id = ?)"
            ).run([.text(sourceID), .text(documentID)])
        }
        try database.prepare("DELETE FROM chunks WHERE source_id = ? AND doc_id = ?")
            .run([.text(sourceID), .text(documentID)])
    }

    // MARK: Unreadable files

    func setUnreadable(sourceID: String, files: [UnreadableFile]) throws {
        try database.transaction {
            try database.prepare("DELETE FROM unreadable WHERE source_id = ?").run([.text(sourceID)])
            let insert = try database.prepare("INSERT OR REPLACE INTO unreadable VALUES(?, ?, ?)")
            for file in files { try insert.run([.text(sourceID), .text(file.documentID), .text(file.reason)]) }
        }
    }

    func unreadable(sourceID: String) throws -> [UnreadableFile] {
        try database.prepare("SELECT doc_id, reason FROM unreadable WHERE source_id = ? ORDER BY doc_id")
            .rows([.text(sourceID)]) { _, row in UnreadableFile(documentID: row.text(0), reason: row.text(1)) }
    }

    // MARK: Vectors

    func chunkCount(sourceID: String? = nil) throws -> Int {
        if let sourceID {
            return try database.prepare("SELECT COUNT(*) FROM chunks WHERE source_id = ?")
                .rows([.text(sourceID)]) { _, row in row.int(0) }.first ?? 0
        }
        return try database.prepare("SELECT COUNT(*) FROM chunks").rows { _, row in row.int(0) }.first ?? 0
    }

    /// Passages without a vector from `embedder`, oldest first.
    func pending(sourceID: String, embedder: String, limit: Int) throws -> [PendingEmbedding] {
        try database.prepare(
            """
            SELECT c.id, d.title, c.header, c.text FROM chunks c
            JOIN documents d ON d.source_id = c.source_id AND d.id = c.doc_id
            WHERE c.source_id = ? AND (c.vec IS NULL OR c.embedder IS NOT ?) ORDER BY c.id LIMIT ?
            """
        ).rows([.text(sourceID), .text(embedder), .int(limit)]) { _, row in
            PendingEmbedding(id: row.int(0), title: row.text(1), header: row.text(2), text: row.text(3))
        }
    }

    func pendingCount(sourceID: String, embedder: String) throws -> Int {
        try database.prepare(
            "SELECT COUNT(*) FROM chunks WHERE source_id = ? AND (vec IS NULL OR embedder IS NOT ?)"
        ).rows([.text(sourceID), .text(embedder)]) { _, row in row.int(0) }.first ?? 0
    }

    func setVectors(_ vectors: [(id: Int, vector: [Float])], embedder: String) throws {
        try database.transaction {
            let update = try database.prepare("UPDATE chunks SET vec = ?, embedder = ? WHERE id = ?")
            for item in vectors {
                let data = item.vector.withUnsafeBufferPointer { Data(buffer: $0) }
                try update.run([.blob(data), .text(embedder), .int(item.id)])
            }
        }
        matrix = nil
    }

    /// The dimensions the search uses for the current index size.
    func searchDimensions(full: Int) throws -> Int {
        try chunkCount() > Self.truncationThreshold ? min(full, Self.truncatedDimensions) : full
    }

    private func loadMatrix(embedder: String, dimensions: Int) throws -> Matrix {
        if let matrix, matrix.embedder == embedder, matrix.dimensions == dimensions { return matrix }
        let statement = try database.prepare(
            "SELECT id, vec FROM chunks WHERE embedder = ? AND vec IS NOT NULL ORDER BY id")
        statement.bind([.text(embedder)])
        var ids: [Int] = []
        var data: [Float] = []
        while try statement.step() {
            let vector = statement.blob(1).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            guard vector.count >= dimensions else { continue }
            ids.append(statement.int(0))
            data.append(contentsOf: Self.truncated(vector, to: dimensions))
        }
        let loaded = Matrix(embedder: embedder, dimensions: dimensions, ids: ids, data: data)
        matrix = loaded
        return loaded
    }

    /// The first `dimensions` of `vector`, with length 1 again.
    static func truncated(_ vector: [Float], to dimensions: Int) -> [Float] {
        guard vector.count > dimensions else { return vector }
        let head = Array(vector.prefix(dimensions))
        var norm: Float = 0
        vDSP_svesq(head, 1, &norm, vDSP_Length(head.count))
        norm = norm.squareRoot()
        return norm > 0 ? head.map { $0 / norm } : head
    }

    /// Passages ranked by cosine similarity to `query` (vectors have length 1, so it is a dot product).
    func vectorRanking(embedder: String, query: [Float], limit: Int, allowed: Set<Int>?) throws -> [Int] {
        let dimensions = try searchDimensions(full: query.count)
        let matrix = try loadMatrix(embedder: embedder, dimensions: dimensions)
        let vector = Self.truncated(query, to: dimensions)
        guard !matrix.ids.isEmpty, vector.count == matrix.dimensions else { return [] }
        var scores = [Float](repeating: 0, count: matrix.ids.count)
        matrix.data.withUnsafeBufferPointer { rows in
            vector.withUnsafeBufferPointer { query in
                cblas_sgemv(
                    CblasRowMajor, CblasNoTrans, Int32(matrix.ids.count), Int32(matrix.dimensions), 1, rows.baseAddress,
                    Int32(matrix.dimensions), query.baseAddress, 1, 0, &scores, 1)
            }
        }
        let order = scores.indices.sorted { scores[$0] > scores[$1] }
        var ranked: [Int] = []
        for index in order {
            if let allowed, !allowed.contains(matrix.ids[index]) { continue }
            ranked.append(matrix.ids[index])
            if ranked.count >= limit { break }
        }
        return ranked
    }
}
