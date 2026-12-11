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
            var reason: String?
            if case .unavailable(let why) = status.availability {
                reason = userMessage(for: ProviderError.unavailable(why))
            }
            return ProviderRow(
                id: status.id, name: status.displayName, isOnDevice: status.isOnDevice,
                isAvailable: status.availability.isAvailable, unavailableReason: reason)
        }
    }
}
