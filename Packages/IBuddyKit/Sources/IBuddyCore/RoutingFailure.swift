/// Why no provider could be chosen for a turn.
public enum RoutingFailure: Error, Sendable, Hashable, UserPresentableError {
    /// One provider that couldn't serve, with why.
    public struct Issue: Sendable, Hashable, Codable {
        /// The provider's name, as shown to the user.
        public let providerName: String
        /// Why it can't serve.
        public let reason: UnavailableReason

        /// Creates an issue.
        public init(providerName: String, reason: UnavailableReason) {
            self.providerName = providerName
            self.reason = reason
        }
    }

    /// Every configured provider is unavailable.
    case noProviderAvailable([Issue])
    /// The mode is "on-device only" and no on-device model can serve.
    case onDeviceOnlyUnavailable([Issue])
    /// The turn has data marked as not allowed in the cloud, and no on-device model can serve.
    case dataCannotLeaveDevice([Issue])

    /// The reasons each provider couldn't serve.
    public var issues: [Issue] {
        switch self {
        case .noProviderAvailable(let issues), .onDeviceOnlyUnavailable(let issues), .dataCannotLeaveDevice(let issues):
            issues
        }
    }

    public var userMessage: String {
        let heading =
            switch self {
            case .noProviderAvailable: localized("routing.error.noProvider")
            case .onDeviceOnlyUnavailable: localized("routing.error.onDeviceOnly")
            case .dataCannotLeaveDevice: localized("routing.error.dataCannotLeaveDevice")
            }
        let reasons = issues.map { "\($0.providerName): \($0.reason.userMessage)" }
        return ([heading] + reasons).joined(separator: "\n")
    }
}
