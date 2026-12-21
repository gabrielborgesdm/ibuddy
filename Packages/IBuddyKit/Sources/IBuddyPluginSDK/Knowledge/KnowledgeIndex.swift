internal import Foundation

/// A plugin's handle on the platform retrieval service.
///
/// It is bound to the plugin that received it: it registers, indexes and searches only that plugin's own
/// sources, and can't see another plugin's.
public protocol KnowledgeIndex: Sendable {
    /// Registers `source` and starts indexing it. Registering an id again replaces the source and keeps its index.
    func register(_ source: any KnowledgeSource) async throws
    /// Removes the source and deletes its index and everything stored from it.
    func unregister(sourceID: String) async throws
    /// The ids of the plugin's sources.
    func sourceIDs() async -> [String]
    /// The status of one of the plugin's sources.
    func status(of sourceID: String) async -> SourceStatus?
    /// Reads every file of the source again.
    func reindex(sourceID: String) async throws
    /// Reads one document of a source again, after the plugin changed it: a new document is added, a changed
    /// one replaced, a missing one removed. The rest of the source isn't read.
    func reindex(sourceID: String, path: String) async throws
    /// Searches the plugin's sources.
    func search(_ request: SearchRequest) async throws -> SearchResults
}

/// A knowledge handle for a context that has no retrieval service.
///
/// Searches return nothing.
public struct UnavailableKnowledgeIndex: KnowledgeIndex {
    /// Creates the handle.
    public init() {}
    public func register(_: any KnowledgeSource) async throws {}
    public func unregister(sourceID _: String) async throws {}
    public func sourceIDs() async -> [String] { [] }
    public func status(of _: String) async -> SourceStatus? { nil }
    public func reindex(sourceID _: String) async throws {}
    public func reindex(sourceID _: String, path _: String) async throws {}
    public func search(_: SearchRequest) async throws -> SearchResults { SearchResults() }
}
