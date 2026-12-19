internal import IBuddyCore
internal import IBuddyPluginSDK
internal import Synchronization

// What the orchestrator keeps track of when a model searches the web during a turn.

extension Orchestrator {
    /// Whether the model searched the web while answering, readable after the request ends, even when it
    /// ended with an error.
    final class SearchMark: Sendable {
        private let value = Mutex(false)

        /// Marks the search, and returns whether it is the first one.
        func mark() -> Bool {
            value.withLock { old in
                defer { old = true }
                return !old
            }
        }

        /// Whether the model searched.
        var isSet: Bool { value.withLock { $0 } }
    }

    /// What a response has said so far, and whether a run of searches is open.
    struct ReadState {
        var text = ""
        var calls: [ToolCall] = []
        var searching = false

        /// Opens a run of searches, and returns whether it is a new one, so its status is shown once.
        mutating func openSearch() -> Bool {
            defer { searching = true }
            return !searching
        }
    }
}

extension EffectivePolicy {
    /// What web search results bring into a turn: untrusted content, which may still go to the cloud.
    static let webSearch = EffectivePolicy(trust: .untrusted, cloudAllowed: true)
}
