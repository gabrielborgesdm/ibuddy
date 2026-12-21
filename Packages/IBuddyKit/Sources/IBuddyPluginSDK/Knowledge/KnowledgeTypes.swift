public import Foundation

// The value types of the platform retrieval service (ADR 0023). They are generic: nothing here names a
// particular source. A source emits documents made of typed blocks; the engine in IBuddyServices turns them
// into passages and searches them.

/// The kind of a block of a document.
public enum BlockKind: String, Sendable, Hashable, Codable, CaseIterable {
    case heading, paragraph, list, task, table, code, callout, image, page

    /// Whether the engine keeps a block of this kind whole, never splitting it across passages.
    public var isAtomic: Bool {
        switch self {
        case .table, .list, .task, .code, .callout: true
        case .heading, .paragraph, .image, .page: false
        }
    }
}

/// Where a block or a hit sits in its document.
public struct Location: Sendable, Hashable, Codable {
    /// The first line, counted from 1.
    public var lineStart: Int?
    /// The last line, counted from 1.
    public var lineEnd: Int?
    /// The page, counted from 1.
    public var page: Int?

    /// Creates a location.
    public init(lineStart: Int? = nil, lineEnd: Int? = nil, page: Int? = nil) {
        self.lineStart = lineStart
        self.lineEnd = lineEnd
        self.page = page
    }

    /// A location with nothing in it.
    public static let none = Self()
}

/// A part of a document: a heading, a paragraph, a table and so on.
public struct Block: Sendable, Hashable, Codable {
    /// What the block is.
    public var kind: BlockKind
    /// Its text, with line breaks as `\n`.
    public var text: String
    /// The heading level, counted from 1. 0 for other blocks.
    public var level: Int
    /// Where it sits in the document.
    public var location: Location

    /// Creates a block.
    public init(kind: BlockKind, text: String, level: Int = 0, location: Location = .none) {
        self.kind = kind
        self.text = text
        self.level = level
        self.location = location
    }
}

/// A document a source hands the engine.
public struct SourceDocument: Sendable, Hashable, Codable {
    /// A stable id inside the source, such as a path relative to its folder.
    public var id: String
    /// The title shown in citations.
    public var title: String
    /// A free-form name for the kind of document, such as `markdown`, `pdf` or `image`.
    ///
    /// Status counts use it.
    public var format: String
    /// When it was last modified.
    public var modified: Date
    /// A hash of its content.
    ///
    /// A document is embedded again only when this changes.
    public var contentHash: String
    /// Properties the source keeps with the document, such as tags.
    public var metadata: [String: String]
    /// The keys of `metadata` that go into each passage's header, in order.
    public var headerKeys: [String]
    /// The blocks, in reading order.
    public var blocks: [Block]

    /// Creates a document.
    public init(
        id: String, title: String, format: String, modified: Date, contentHash: String,
        metadata: [String: String] = [:], headerKeys: [String] = [], blocks: [Block]
    ) {
        self.id = id
        self.title = title
        self.format = format
        self.modified = modified
        self.contentHash = contentHash
        self.metadata = metadata
        self.headerKeys = headerKeys
        self.blocks = blocks
    }
}

/// What a source knows about a document without reading it.
///
/// The engine compares it with what it indexed.
public struct DocumentStamp: Sendable, Hashable, Codable {
    /// The document's id.
    public var id: String
    /// Its size in bytes.
    public var size: Int
    /// When it was last modified.
    public var modified: Date
    /// Whether the file is still in iCloud and must be downloaded before it can be read.
    public var isInCloud: Bool

    /// Creates a stamp.
    public init(id: String, size: Int, modified: Date, isInCloud: Bool = false) {
        self.id = id
        self.size = size
        self.modified = modified
        self.isInCloud = isInCloud
    }
}

/// Why a source couldn't hand over a document.
public enum SourceReadError: Error, Sendable, Hashable {
    /// The document isn't downloaded from iCloud yet.
    case inCloud
    /// The document is gone.
    case missing
    /// The document couldn't be read, with a reason the user can read.
    case unreadable(String)
}

/// A place knowledge comes from, such as a folder or a notes vault.
///
/// A plugin registers its sources with ``PluginContext/knowledge``.
public protocol KnowledgeSource: Sendable {
    /// A unique id.
    var id: String { get }
    /// The name shown to the user.
    var name: String { get }
    /// Whether text from the source may reach cloud models, until the user changes it for this source.
    var dataPolicy: DataPolicy { get }
    /// Whether text from the source may contain attacker-controlled instructions.
    var trust: OutputTrust { get }

    /// Every document the source holds, without reading them.
    func inventory() async throws -> [DocumentStamp]
    /// Reads one document.
    func load(_ documentID: String) async throws -> SourceDocument
    /// Asks for a document that is still in iCloud to be downloaded.
    func requestDownload(_ documentID: String) async
    /// The stamp of one document, or `nil` when it isn't there. The default looks in ``inventory()``.
    func stamp(of documentID: String) async throws -> DocumentStamp?
}

extension KnowledgeSource {
    /// Looks the document up in the inventory.
    public func stamp(of documentID: String) async throws -> DocumentStamp? {
        try await inventory().first { $0.id == documentID }
    }

    /// Does nothing.
    public func requestDownload(_: String) async {}
}

/// How far a search reaches.
public enum KnowledgeScope: String, Sendable, Hashable, Codable {
    /// Everything the user connected.
    case global
}

/// What a search returns for each document.
public enum SearchKind: String, Sendable, Hashable, Codable {
    /// At most one passage per document: finding the note.
    case note
    /// Up to two passages per document: finding the answer.
    case passage
}

/// A search.
public struct SearchRequest: Sendable, Hashable {
    /// What to look for.
    public var query: String
    /// Whether to find documents or passages.
    public var kind: SearchKind
    /// The most hits to return.
    public var limit: Int
    /// Only documents whose id starts with this folder.
    public var folder: String?
    /// Only documents tagged with this.
    public var tag: String?
    /// Only documents modified on or after this.
    public var from: Date?
    /// Only documents modified on or before this.
    public var to: Date?
    /// Only passages that contain a block of this kind.
    public var blockKind: BlockKind?

    /// Creates a search.
    public init(
        query: String, kind: SearchKind = .passage, limit: Int = 5, folder: String? = nil, tag: String? = nil,
        from: Date? = nil, to: Date? = nil, blockKind: BlockKind? = nil
    ) {
        self.query = query
        self.kind = kind
        self.limit = limit
        self.folder = folder
        self.tag = tag
        self.from = from
        self.to = to
        self.blockKind = blockKind
    }
}

/// A piece of knowledge found by search.
public struct KnowledgeHit: Sendable, Hashable, Codable {
    /// The id of the source that holds it.
    public let sourceID: String
    /// The id of the document, inside the source.
    public let documentID: String
    /// A title for the citation.
    public let title: String
    /// The matching text.
    public let excerpt: String
    /// The headings above the passage, outermost first.
    public let headingPath: [String]
    /// The kind of the passage's main block.
    public let blockKind: BlockKind
    /// Where in the document the passage is.
    public let location: Location
    /// How far the search reached.
    public let scope: KnowledgeScope
    /// Whether the passage may reach cloud models.
    public let dataPolicy: DataPolicy
    /// Whether the passage may contain attacker-controlled instructions.
    public let trust: OutputTrust
    /// Whether meaning-based search ranked it. `false` means it matched words only.
    public let semantic: Bool

    /// Creates a hit.
    public init(
        sourceID: String, documentID: String = "", title: String, excerpt: String, headingPath: [String] = [],
        blockKind: BlockKind = .paragraph, location: Location = .none, scope: KnowledgeScope = .global,
        dataPolicy: DataPolicy = .unrestricted, trust: OutputTrust = .untrusted, semantic: Bool = false
    ) {
        self.sourceID = sourceID
        self.documentID = documentID
        self.title = title
        self.excerpt = excerpt
        self.headingPath = headingPath
        self.blockKind = blockKind
        self.location = location
        self.scope = scope
        self.dataPolicy = dataPolicy
        self.trust = trust
        self.semantic = semantic
    }
}

/// Why a search matched words only.
public enum WordsOnlyReason: Sendable, Hashable, Codable {
    case modelNotDownloaded
    case modelDownloading
    case modelLoading
    case modelCannotRun
    case indexing(done: Int, total: Int)

    /// The reason in the words the user reads, after "Searching by words only:".
    public var message: String {
        switch self {
        case .modelNotDownloaded: "the search model isn't downloaded"
        case .modelDownloading: "the search model is still downloading"
        case .modelLoading: "the search model is loading"
        case .modelCannotRun: "the search model can't run on this iPhone"
        case .indexing(let done, let total): "still indexing (\(done) of \(total) files)"
        }
    }
}

/// The result of a search.
public struct SearchResults: Sendable, Hashable {
    /// The hits, best first.
    public var hits: [KnowledgeHit]
    /// Why the search matched words only, or `nil` when meaning-based search ran.
    public var wordsOnlyReason: WordsOnlyReason?

    /// Creates results.
    public init(hits: [KnowledgeHit] = [], wordsOnlyReason: WordsOnlyReason? = nil) {
        self.hits = hits
        self.wordsOnlyReason = wordsOnlyReason
    }
}

/// Where the search model stands.
public enum SearchModelState: Sendable, Hashable {
    case notDownloaded
    case waitingForWiFi
    case downloading(receivedBytes: Int64, totalBytes: Int64)
    case downloadFailed
    case noStorage
    case preparing
    case loading
    case ready
    case cannotRun
}

/// A file a source couldn't read, and why.
public struct UnreadableFile: Sendable, Hashable, Codable {
    /// The document's id.
    public var documentID: String
    /// Why, in words the user reads.
    public var reason: String

    /// Creates an entry.
    public init(documentID: String, reason: String) {
        self.documentID = documentID
        self.reason = reason
    }
}

/// Turns text into vectors that are close when the texts mean the same, in any language.
public protocol Embedder: Sendable {
    /// Names the model and its settings. Vectors of different embedders are never mixed.
    var identifier: String { get }
    /// The length of every vector.
    var dimensions: Int { get }
    /// Embeds search queries. Vectors are normalized to length 1.
    func embed(queries: [String]) async throws -> [[Float]]
    /// Embeds documents. Vectors are normalized to length 1.
    func embed(documents: [(title: String, text: String)]) async throws -> [[Float]]
}
