public import IBuddyCore

/// An ``AccessTokenSource`` a test controls.
public actor FakeAccessTokenSource: AccessTokenSource {
    /// The token handed out.
    public var token: String
    /// What the account reports while there is no session. `nil` means there is one.
    public var missingReason: UnavailableReason?
    /// What a renewal after a rejection does: gives a new token, or fails.
    public var renewal: Result<String, ProviderError>
    /// The tokens a renewal was asked about, in order.
    public private(set) var rejectedTokens: [String] = []
    /// The reasons the session was ended with, in order.
    public private(set) var endedSessions: [UnavailableReason] = []

    /// Creates a source that hands out `token`.
    public init(
        token: String = "token-1", missingReason: UnavailableReason? = nil,
        renewal: Result<String, ProviderError> = .success("token-2")
    ) {
        self.token = token
        self.missingReason = missingReason
        self.renewal = renewal
    }

    public func accessToken() async throws -> String {
        if let missingReason { throw ProviderError.unavailable(missingReason) }
        return token
    }

    public func renewAfterRejection(of token: String) async throws -> String {
        rejectedTokens.append(token)
        let result = try renewal.get()
        self.token = result
        return result
    }

    public func missingSessionReason() async -> UnavailableReason? { missingReason }

    public func endSession(_ reason: UnavailableReason) async {
        endedSessions.append(reason)
        missingReason = reason == .planNotEligible ? .planNotEligible : .signedOut
    }
}
