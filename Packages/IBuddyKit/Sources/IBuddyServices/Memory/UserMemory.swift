public import Foundation

/// The facts the user keeps about themselves.
public struct UserProfile: Sendable, Hashable {
    /// The user's name.
    public var name: String?
    /// The city the user lives in.
    public var homeCity: String?

    /// Creates a profile.
    public init(name: String? = nil, homeCity: String? = nil) {
        self.name = name
        self.homeCity = homeCity
    }

    /// Whether no fact is set.
    public var isEmpty: Bool { name == nil && homeCity == nil }
}

/// Stores the user's profile facts.
///
/// They persist across launches.
public final class UserMemory: @unchecked Sendable {  // SAFETY: UserDefaults is thread-safe.
    private let defaults: UserDefaults

    private enum Key {
        static let name = "memory.name"
        static let homeCity = "memory.homeCity"
    }

    /// Creates memory backed by `defaults`.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The facts that are set.
    public var profile: UserProfile {
        UserProfile(name: defaults.string(forKey: Key.name), homeCity: defaults.string(forKey: Key.homeCity))
    }

    /// Sets the name. `nil` or blank clears it.
    public func setName(_ name: String?) {
        store(name, forKey: Key.name)
    }

    /// Sets the home city. `nil` or blank clears it.
    public func setHomeCity(_ city: String?) {
        store(city, forKey: Key.homeCity)
    }

    private func store(_ value: String?, forKey key: String) {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            defaults.set(trimmed, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
