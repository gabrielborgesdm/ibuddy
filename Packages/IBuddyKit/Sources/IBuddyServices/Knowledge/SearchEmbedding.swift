internal import Foundation
public import IBuddyCore
public import IBuddyPluginSDK

/// Where the engine gets its embedder, and what it can say about the search model.
public protocol SearchEmbedding: Sendable {
    /// Where the search model stands, without loading anything.
    func state() async -> SearchModelState
    /// The embedder when the model is ready, loading it if that is needed and takes at most `deadline`.
    /// `nil` means search matches words only for now.
    func embedder(within deadline: Duration?) async -> (any Embedder)?
    /// The state, now and whenever it changes.
    func stateUpdates() -> AsyncStream<SearchModelState>
}

/// No search model: search matches words only.
///
/// Used in extensions, which never load the embedder.
public struct NoSearchModel: SearchEmbedding {
    /// Creates the value.
    public init() {}
    public func state() async -> SearchModelState { .notDownloaded }
    public func embedder(within _: Duration?) async -> (any Embedder)? { nil }
    public func stateUpdates() -> AsyncStream<SearchModelState> {
        AsyncStream { continuation in
            continuation.yield(.notDownloaded)
            continuation.finish()
        }
    }
}

/// What the engine needs to know about a source's data policy, for the agent.
public struct OwnedSource: Sendable, Hashable {
    /// The source's id.
    public let id: String
    /// The name shown to the user.
    public let name: String
    /// Whether cloud models may read it: the user's choice, or the source's own policy until then.
    public let dataPolicy: DataPolicy
    /// Whether its text may contain attacker-controlled instructions.
    public let trust: OutputTrust

    /// Creates the value.
    public init(id: String, name: String, dataPolicy: DataPolicy, trust: OutputTrust) {
        self.id = id
        self.name = name
        self.dataPolicy = dataPolicy
        self.trust = trust
    }
}

/// Why the engine refused or couldn't do something.
public enum KnowledgeError: Error, Sendable, Hashable {
    /// Another plugin already registered a source with this id.
    case sourceIDTaken(String)
    /// The plugin has no source with this id.
    case unknownSource(String)
    /// The device is locked and protected data can't be read yet.
    case protectedDataUnavailable
    /// The source's folder can't be opened any more: the user has to choose it again.
    case sourceNeedsAccess
}

extension KnowledgeError: UserFacingError {
    public var userMessageKey: String {
        switch self {
        case .sourceIDTaken, .unknownSource: "error.knowledge.source"
        case .protectedDataUnavailable: "error.knowledge.protectedData"
        case .sourceNeedsAccess: "error.knowledge.needsAccess"
        }
    }
}
