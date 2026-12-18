public import IBuddyCore
internal import Synchronization

/// Remembers dictation languages in memory, for tests and previews.
public final class InMemoryDictationMemory: DictationLanguageMemory, Sendable {
    private let identifiers: Mutex<[String]>

    /// Creates a memory holding `identifiers`, most recent first.
    public init(_ identifiers: [String] = []) {
        self.identifiers = Mutex(identifiers)
    }

    public var recentDictationLocales: [String] { identifiers.withLock { $0 } }

    public func useDictationLocale(_ identifier: String) {
        identifiers.withLock { list in
            list.removeAll { $0 == identifier }
            list.insert(identifier, at: 0)
            list = Array(list.prefix(DictationLanguageMemoryLimit.count))
        }
    }

    public func forgetDictationLocale(_ identifier: String) {
        identifiers.withLock { $0.removeAll { $0 == identifier } }
    }
}
