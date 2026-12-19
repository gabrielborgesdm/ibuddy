/// Secrets (API keys, tokens) private to one owner, such as a plugin or a provider account.
///
/// They live in the Keychain only.
public protocol SecretStore: Sendable {
    /// The secret stored under `key`.
    func secret(forKey key: String) async throws -> String?
    /// Stores `secret` under `key`. `nil` removes it.
    func setSecret(_ secret: String?, forKey key: String) async throws
}
