public import Foundation

/// What the engine says about one source.
///
/// The Sources screen draws it.
public struct SourceStatus: Sendable, Hashable, Identifiable {
    /// What the source is doing.
    public enum Phase: Sendable, Hashable {
        /// Nothing to do: the index is current.
        case idle
        /// Reading files into the index.
        case indexing
        /// Adding search by meaning to documents already indexed by words.
        case addingMeaning
        /// Stopped until the app is open.
        case paused
        /// The source's folder can't be opened.
        case needsAccess
        /// The index couldn't be updated.
        case failed
    }

    /// The source's id.
    public var id: String
    /// The name shown to the user.
    public var name: String
    /// The plugin that owns the source.
    public var ownerPluginID: String
    /// What the source is doing.
    public var phase: Phase
    /// Files processed so far in this pass.
    public var filesDone: Int
    /// Files to process in this pass.
    public var filesTotal: Int
    /// When the index was last brought up to date.
    public var updatedAt: Date?
    /// How many documents of each format are indexed.
    public var counts: [String: Int]
    /// Files still in iCloud.
    public var inCloud: Int
    /// Files that couldn't be read.
    public var unreadable: [UnreadableFile]
    /// Whether cloud models may read this source.
    public var cloudAllowed: Bool
    /// Where the search model stands.
    public var model: SearchModelState

    /// Creates a status.
    public init(
        id: String, name: String, ownerPluginID: String, phase: Phase = .idle, filesDone: Int = 0,
        filesTotal: Int = 0, updatedAt: Date? = nil, counts: [String: Int] = [:], inCloud: Int = 0,
        unreadable: [UnreadableFile] = [], cloudAllowed: Bool = true, model: SearchModelState = .notDownloaded
    ) {
        self.id = id
        self.name = name
        self.ownerPluginID = ownerPluginID
        self.phase = phase
        self.filesDone = filesDone
        self.filesTotal = filesTotal
        self.updatedAt = updatedAt
        self.counts = counts
        self.inCloud = inCloud
        self.unreadable = unreadable
        self.cloudAllowed = cloudAllowed
        self.model = model
    }

    /// Why search matches words only for this source, or `nil` when it uses meaning too.
    public var wordsOnlyReason: WordsOnlyReason? {
        switch model {
        case .ready: phase == .addingMeaning ? .indexing(done: filesDone, total: filesTotal) : nil
        case .notDownloaded, .waitingForWiFi, .downloadFailed, .noStorage: .modelNotDownloaded
        case .downloading, .preparing: .modelDownloading
        case .loading: .modelLoading
        case .cannotRun: .modelCannotRun
        }
    }
}
