public import IBuddyCore

/// What the routing policy needs to know about one provider.
public struct ProviderStatus: Sendable, Hashable {
    /// The provider's id.
    public let id: ProviderID
    /// The name shown to the user.
    public let displayName: String
    /// Whether the model runs on this device.
    public let isOnDevice: Bool
    /// Whether it can serve right now.
    public let availability: ProviderAvailability

    /// Creates a status.
    public init(id: ProviderID, displayName: String, isOnDevice: Bool, availability: ProviderAvailability) {
        self.id = id
        self.displayName = displayName
        self.isOnDevice = isOnDevice
        self.availability = availability
    }
}

/// The user's routing settings.
public struct RoutingConfiguration: Sendable, Hashable {
    /// How providers are chosen.
    public var mode: RoutingMode
    /// The provider the user chose as their default, if any.
    public var defaultProviderID: ProviderID?

    /// Creates a configuration.
    public init(mode: RoutingMode = .fallbackChain, defaultProviderID: ProviderID? = nil) {
        self.mode = mode
        self.defaultProviderID = defaultProviderID
    }
}

/// The providers a turn may use, in the order to try them.
public enum RoutingDecision: Sendable, Hashable {
    /// Try these, in order. Each is available and allowed.
    case serve([ProviderID])
    /// No provider may serve the turn.
    case fail(RoutingFailure)
}

/// Decides which provider serves a turn (design D5).
///
/// It is a pure function: the same inputs always give the
/// same answer.
public enum ModelRoutingPolicy {
    /// The providers to try for a turn.
    ///
    /// - Parameters:
    ///   - configuration: The user's routing settings.
    ///   - providers: Every configured provider, in the order of the user's Settings.
    ///   - cloudAllowed: Whether everything in the turn may be sent to a cloud provider.
    /// - Returns: The providers to try, or why none may serve the turn.
    public static func decide(
        configuration: RoutingConfiguration, providers: [ProviderStatus], cloudAllowed: Bool
    ) -> RoutingDecision {
        let candidates = Self.candidates(configuration: configuration, providers: providers)
            .filter { cloudAllowed || $0.isOnDevice }
        let available = candidates.filter { $0.availability.isAvailable }
        if !available.isEmpty { return .serve(available.map(\.id)) }

        let issues = candidates.compactMap { candidate -> RoutingFailure.Issue? in
            guard case .unavailable(let reason) = candidate.availability else { return nil }
            return RoutingFailure.Issue(providerName: candidate.displayName, reason: reason)
        }
        if configuration.mode == .onDeviceOnly { return .fail(.onDeviceOnlyUnavailable(issues)) }
        if !cloudAllowed { return .fail(.dataCannotLeaveDevice(issues)) }
        return .fail(.noProviderAvailable(issues))
    }

    /// Every provider the mode allows, in the order to try them, before availability and data rules apply.
    private static func candidates(
        configuration: RoutingConfiguration, providers: [ProviderStatus]
    )
        -> [ProviderStatus]
    {
        let chosen = configuration.defaultProviderID.flatMap { id in providers.first { $0.id == id } }
        let onDevice = providers.filter(\.isOnDevice)
        switch configuration.mode {
        case .onDeviceOnly: return onDevice
        case .userDefault: return [chosen ?? onDevice.first].compactMap { $0 }
        case .fallbackChain:
            var ordered: [ProviderStatus] = []
            for provider in [chosen].compactMap({ $0 }) + onDevice + providers where !ordered.contains(provider) {
                ordered.append(provider)
            }
            return ordered
        }
    }
}
