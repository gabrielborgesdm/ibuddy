public import IBuddyAgent
public import IBuddyCore
public import IBuddyServices
public import Observation

/// One model provider as Settings → Providers shows it.
public struct ProviderRow: Identifiable, Sendable, Hashable {
    public let id: ProviderID
    public let name: String
    /// Whether the model runs on this device.
    public let isOnDevice: Bool
    /// Whether it can serve requests now.
    public let isAvailable: Bool
    /// Why it can't, in words the user can read. `nil` when it is available.
    public let unavailableReason: String?
    /// Why it can't, as the provider reports it. `nil` when it is available.
    public let reason: UnavailableReason?
}

/// One entry of the "Preferred model" picker.
public struct ProviderChoice: Identifiable, Sendable, Hashable {
    public let id: ProviderID
    public let name: String
    /// A short note shown next to the name, such as "Signed out".
    public let note: String?
}

/// The state of Settings → Providers: which models are available, and how they are chosen.
@Observable @MainActor
public final class ProvidersSettingsModel {
    /// The providers, in the order the app lists them.
    public private(set) var rows: [ProviderRow] = []

    /// How a provider is chosen for a turn.
    public var routingMode: RoutingMode {
        didSet { preferences.routingMode = routingMode }
    }

    /// The provider the user prefers, or `nil` to let the app choose.
    public var defaultProviderID: ProviderID? {
        didSet { preferences.defaultProviderID = defaultProviderID }
    }

    private let statuses: @Sendable () async -> [ProviderStatus]
    private let preferences: UserPreferences

    /// Creates the model.
    ///
    /// - Parameters:
    ///   - statuses: Reads where each provider stands.
    ///   - preferences: Where the choices are kept.
    public init(statuses: @escaping @Sendable () async -> [ProviderStatus], preferences: UserPreferences) {
        self.statuses = statuses
        self.preferences = preferences
        routingMode = preferences.routingMode
        defaultProviderID = preferences.defaultProviderID
    }

    /// Reads where each provider stands again.
    public func refresh() async {
        rows = await statuses().map { status in
            var message: String?
            var reason: UnavailableReason?
            if case .unavailable(let why) = status.availability {
                message = userMessage(for: ProviderError.unavailable(why))
                reason = why
            }
            return ProviderRow(
                id: status.id, name: status.displayName, isOnDevice: status.isOnDevice,
                isAvailable: status.availability.isAvailable, unavailableReason: message, reason: reason)
        }
    }

    /// What the "Preferred model" picker lists.
    ///
    /// ChatGPT is listed only while the user is signed in, or while it is already the preferred model, when it is
    /// marked as signed out so the choice never disappears silently.
    public var defaultChoices: [ProviderChoice] {
        rows.compactMap { row in
            let needsSignIn = row.id == .chatGPT && (row.reason == .signedOut || row.reason == .planNotEligible)
            if needsSignIn {
                guard row.id == defaultProviderID else { return nil }
                return ProviderChoice(
                    id: row.id, name: row.name,
                    note: String(localized: "settings.defaultProvider.signedOut", bundle: .module))
            }
            return ProviderChoice(id: row.id, name: row.name, note: nil)
        }
    }
}
