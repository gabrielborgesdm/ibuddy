/// How the user wants models chosen for each turn.
///
/// ``userDefault`` is listed first because it is the mode a new user starts with: the app never moves a
/// turn to another model without asking.
public enum RoutingMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// Use the default provider only. When it can't serve, the turn stops and offers another provider.
    case userDefault
    /// Try the default provider, then the on-device model, then the others in Settings order.
    ///
    /// This is the one mode that switches providers without asking.
    case fallbackChain
    /// Use on-device models only. Never contact the cloud.
    case onDeviceOnly
}
