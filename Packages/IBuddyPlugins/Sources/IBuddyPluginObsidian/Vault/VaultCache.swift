internal import Foundation
internal import Synchronization

/// What the plugin last saw of each vault, readable without waiting.
///
/// A confirmation is written by a function that can't wait for the vault, so it reads this: the notes at the last
/// scan, and the vault's settings. A scan runs when a vault is connected, at launch, and whenever the app becomes
/// active, so it is current enough to say "new note" or "existing note". The write itself looks again.
final class VaultCache: Sendable {
    struct Entry: Sendable {
        var sourceID: String
        var name: String
        var links: VaultLinks
        var settings: VaultSettings
        /// Whether the daily notes template is a note in the vault.
        var hasDailyTemplate: Bool
    }

    private let entries = Mutex<[String: Entry]>([:])

    func update(_ entry: Entry) { entries.withLock { $0[entry.sourceID] = entry } }

    func remove(_ sourceID: String) { entries.withLock { $0[sourceID] = nil } }

    /// The vault named `name`, or the first one connected.
    func entry(named name: String?) -> Entry? {
        entries.withLock { all in
            let sorted = all.sorted { $0.key < $1.key }.map(\.value)
            if sorted.count > 1, let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
                let match = sorted.first(where: { ObsidianTools.sameName($0.name, name) })
            {
                return match
            }
            return sorted.first
        }
    }
}
