public import Foundation
public import IBuddyCore
internal import Synchronization

/// A Keychain that lives in memory, for tests of namespacing and secret handling.
public final class InMemoryKeychain: KeychainAccess, Sendable {
    private struct Key: Hashable {
        let service: String
        let account: String
    }

    private let items = Mutex<[Key: Data]>([:])

    /// Creates an empty keychain.
    public init() {}

    public func read(service: String, account: String) throws -> Data? {
        items.withLock { $0[Key(service: service, account: account)] }
    }

    public func write(_ data: Data?, service: String, account: String) throws {
        items.withLock { $0[Key(service: service, account: account)] = data }
    }

    /// Every stored value as UTF-8 text, for asserting that a secret did or didn't land somewhere.
    public var storedStrings: [String] {
        items.withLock { $0.values.compactMap { String(bytes: $0, encoding: .utf8) } }
    }

    /// The number of stored items.
    public var count: Int { items.withLock { $0.count } }

    /// Whether nothing is stored.
    public var isEmpty: Bool { items.withLock { $0.isEmpty } }
}
