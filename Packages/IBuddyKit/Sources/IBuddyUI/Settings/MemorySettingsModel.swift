public import IBuddyServices
public import Observation

/// The state of Settings → Memory: what the user has told IBuddy about themselves.
@Observable @MainActor
public final class MemorySettingsModel {
    /// The user's name.
    ///
    /// Blank clears it.
    public var name: String {
        didSet { memory.setName(name) }
    }

    /// Where the user lives.
    ///
    /// Blank clears it.
    public var homeCity: String {
        didSet { memory.setHomeCity(homeCity) }
    }

    /// Whether these facts may be sent to cloud models.
    public var allowsCloud: Bool {
        didSet { preferences.memoryCloudConsent = allowsCloud }
    }

    private let memory: UserMemory
    private let preferences: UserPreferences

    /// Creates the model.
    public init(memory: UserMemory, preferences: UserPreferences) {
        self.memory = memory
        self.preferences = preferences
        name = memory.profile.name ?? ""
        homeCity = memory.profile.homeCity ?? ""
        allowsCloud = preferences.memoryCloudConsent
    }
}
