/// How the user wants models chosen for each turn.
public enum RoutingMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// Try the default provider, then the on-device model, then the others in Settings order.
    case fallbackChain
    /// Use the default provider only.
    case userDefault
    /// Use on-device models only. Never contact the cloud.
    case onDeviceOnly
}
