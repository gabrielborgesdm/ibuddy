/// Gives a provider the access token of an account the user signed in to.
///
/// The provider knows nothing about how the token was obtained or renewed. Every method throws a
/// ``ProviderError``.
public protocol AccessTokenSource: Sendable {
    /// A token that is valid for at least the next few minutes, renewed first when it is about to expire.
    ///
    /// Throws ``ProviderError/unavailable(_:)`` with ``UnavailableReason/signedOut`` when there is no
    /// session or it can't be renewed, and ``ProviderError/network`` when the renewal couldn't be sent.
    func accessToken() async throws -> String

    /// A fresh token, after the service rejected `token`.
    ///
    /// It renews only when `token` is still the stored one, so turns rejected together share one renewal.
    /// If the stored token is already a different one, that one is returned.
    func renewAfterRejection(of token: String) async throws -> String

    /// Why the account has no session, or `nil` while it has one.
    ///
    /// It answers from what is stored, without touching the network.
    func missingSessionReason() async -> UnavailableReason?

    /// Ends the session because the service refused it, and records `reason` for Settings.
    func endSession(_ reason: UnavailableReason) async
}
