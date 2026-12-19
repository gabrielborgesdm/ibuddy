public import Foundation
internal import IBuddyCore

// Protocol skeletons for services later milestones implement. They exist now so the layers that will use
// them don't change shape when the implementations arrive.

/// Opens files and folders the user chose, using security-scoped bookmarks.
///
/// Arrives with Knowledge (M5).
public protocol FileAccess: Sendable {
    /// A bookmark that keeps access to `url` across launches.
    func bookmark(for url: URL) async throws -> Data
    /// The URL a bookmark points to, with access started.
    func resolve(_ bookmark: Data) async throws -> URL
}

/// An account the user connected, such as a mail or music account.
public struct Account: Sendable, Hashable, Identifiable {
    public let id: String
    /// The plugin that owns the account.
    public let pluginID: String
    /// The name shown in Settings.
    public let label: String

    /// Creates an account value.
    public init(id: String, pluginID: String, label: String) {
        self.id = id
        self.pluginID = pluginID
        self.label = label
    }
}

/// Lists the accounts users connected.
///
/// Arrives with the first account-based plugin.
public protocol AccountStore: Sendable {
    /// The accounts connected for `pluginID`.
    func accounts(for pluginID: String) async throws -> [Account]
}
