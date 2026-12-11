public import Foundation

/// Reads and writes raw Keychain items.
///
/// The Keychain-backed secret store sits on top of this port, so its namespacing is testable without a
/// real Keychain. Core declares it because Core has no Security framework.
public protocol KeychainAccess: Sendable {
    /// The data stored for `account` in `service`, or `nil`.
    func read(service: String, account: String) throws -> Data?

    /// Stores `data` for `account` in `service`. `nil` removes the item.
    func write(_ data: Data?, service: String, account: String) throws
}
