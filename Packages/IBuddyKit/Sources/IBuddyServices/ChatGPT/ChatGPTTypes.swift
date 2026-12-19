public import Foundation
public import IBuddyCore

/// Where OpenAI's endpoints are, and the values every sign-in request carries.
///
/// The defaults are OpenAI's. Everything read from the sign-in configuration is checked against
/// ``signInHost`` before it is used, so a document can never name a host that gets a code or a token.
public struct ChatGPTConfiguration: Sendable {
    /// The sign-in configuration document.
    public var discoveryURL = URL(string: "https://auth.openai.com/.well-known/openid-configuration")
    /// The only issuer accepted.
    public var issuer = "https://auth.openai.com"
    /// The only host the sign-in endpoints may be on.
    public var signInHost = "auth.openai.com"
    /// The API's base URL.
    public var apiBase = URL(string: "https://api.openai.com/v1")
    /// The resource the tokens are issued for.
    public var resource = "https://api.openai.com/v1"
    /// Where the user manages how much of their plan IBuddy may use.
    public var usageSettings = URL(string: "https://chatgpt.com/settings/usage")
    /// The name OpenAI shows on its approval page the first time.
    public var agentName = "IBuddy"
    /// How long sign-out waits for the revocation before giving up, in seconds.
    public var revocationTimeout: Double = 5

    /// Creates OpenAI's configuration.
    public init() {}

    static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static let planScope = "chatgpt.tokens.use.direct"
    static let dynamicClientID = "dynamic_agent_client"
}

/// Whether the user is signed in to ChatGPT.
public enum ChatGPTSessionState: Sendable, Hashable {
    /// No session. `endedBecause` says why it ended when the user didn't sign out.
    case signedOut(endedBecause: UnavailableReason?)
    /// A session exists.
    case signedIn(email: String?)

    /// Whether a session exists.
    public var isSignedIn: Bool {
        if case .signedIn = self { return true }
        return false
    }
}

/// Why a sign-in didn't produce a session.
public enum ChatGPTSignInError: Error, Sendable, Hashable {
    /// A callback arrived with no sign-in in progress.
    case noSignInInProgress
    /// The user declined on OpenAI's page.
    case declined
    /// The response wasn't the one IBuddy asked for, or its ID token didn't check out.
    case rejected
    /// OpenAI signed the user in but didn't grant use of the plan.
    case planUsageNotGranted
    /// OpenAI's sign-in configuration named an issuer or endpoint it shouldn't.
    case configurationRefused
    /// OpenAI couldn't be reached.
    case offline
    /// OpenAI refused the registration IBuddy had stored. It was cleared, so signing in again registers anew.
    case registrationRefused
    /// Anything else.
    case failed
}

/// Receives OpenAI's redirect back to the app.
public protocol CallbackReceiver: Sendable {
    /// Starts listening and returns the redirect address to put in the sign-in request.
    ///
    /// Only a request that carries `state` is a callback. Anything else is ignored.
    func start(state: String) async throws -> URL
    /// Waits for the callback, and returns its address. Returns `nil` when the receiver is stopped or times out.
    func waitForCallback() async -> URL?
    /// Stops listening.
    func stop() async
}

/// A sign-in that has started.
///
/// Open ``authorizeURL`` in the secure browser sheet.
public struct SignInAttempt: Sendable {
    /// What to open in the browser sheet.
    public let authorizeURL: URL
    /// Waits for OpenAI's callback to reach the app, and returns its address, or `nil` if the attempt ended.
    public let waitForCallback: @Sendable () async -> URL?

    /// Creates an attempt.
    public init(authorizeURL: URL, waitForCallback: @escaping @Sendable () async -> URL?) {
        self.authorizeURL = authorizeURL
        self.waitForCallback = waitForCallback
    }
}

/// What is kept in the Keychain between launches.
struct StoredSession: Sendable, Hashable {
    var refreshToken: String
    var clientID: String
    var accessToken: String?
    var accessExpiry: Date
    var earliestRefresh: Date?
    var email: String?
}

/// The access token item, stored as one JSON value.
struct StoredAccessToken: Codable, Sendable {
    var token: String
    var expiresAt: Date
    var earliestRefreshAt: Date?
}

/// OpenAI's answer to a code exchange or a refresh.
struct TokenResponse: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String
    let idToken: String?
    let expiresIn: Double?
    let scope: String?
    let earliestRefreshAt: Double?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case idToken = "id_token"
        case expiresIn = "expires_in"
        case scope
        case earliestRefreshAt = "earliest_refresh_at"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        refreshToken = try container.decode(String.self, forKey: .refreshToken)
        idToken = try container.decodeIfPresent(String.self, forKey: .idToken)
        expiresIn = try? container.decodeIfPresent(Double.self, forKey: .expiresIn)
        scope = try container.decodeIfPresent(String.self, forKey: .scope)
        if let number = try? container.decodeIfPresent(Double.self, forKey: .earliestRefreshAt) {
            earliestRefreshAt = number
        } else if let text = try? container.decodeIfPresent(String.self, forKey: .earliestRefreshAt) {
            earliestRefreshAt = Double(text)
        } else {
            earliestRefreshAt = nil
        }
    }

    /// The time `earliest_refresh_at` names.
    ///
    /// OpenAI sends Unix seconds, and a millisecond value is accepted too.
    var earliestRefreshDate: Date? {
        earliestRefreshAt.map { Date(timeIntervalSince1970: $0 > 1e12 ? $0 / 1000 : $0) }
    }
}
