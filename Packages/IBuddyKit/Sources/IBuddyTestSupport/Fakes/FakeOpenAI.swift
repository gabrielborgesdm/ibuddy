public import Foundation
internal import Synchronization

/// A stand-in for OpenAI's sign-in and API hosts, served through ``StubNetwork``.
///
/// Tests set how it behaves, then read what it received. It signs ID tokens for real, so the app's
/// verification runs unchanged.
public final class FakeOpenAI: Sendable {
    /// What the fake answers.
    public struct Behavior: Sendable {
        /// The `client_id` the fake issues, and the audience of its ID tokens.
        public var clientID = "client-issued-1"
        /// The scope the token endpoint grants.
        public var scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
        /// The account's `sub`.
        public var subject = "user-1"
        /// The account's email.
        public var email: String? = "ana@example.test"
        /// The nonce the ID tokens carry.
        ///
        /// A test sets it from the sign-in address.
        public var nonce = ""
        /// An error code the code exchange answers with, instead of tokens.
        public var exchangeError: String?
        /// An error code the refresh grant answers with, instead of tokens.
        public var refreshError: String?
        /// A status the refresh grant answers with, instead of tokens (for example 503).
        public var refreshStatus = 200
        /// The status the revocation endpoint answers with.
        public var revocationStatus = 200
        /// The status `GET /models` answers with, when it isn't 200.
        public var modelsStatus = 200
        /// The error code in a failing `GET /models` body.
        public var modelsError: String?
        /// The models listed.
        public var models: [Model] = [
            Model("gpt-5.6-luna", "GPT-5.6 Luna", 272_000), Model("gpt-6-luna", "GPT-6 Luna", 272_000),
            Model("hidden-model", "Hidden", 1000, visibility: "hide"),
        ]
        /// Access tokens the API refuses with a 401, whatever their age.
        public var rejectedAccessTokens: Set<String> = []
        /// Make every request fail as if the device were offline.
        public var offline = false
        /// The lifetime the token endpoint reports, in seconds.
        public var expiresIn: Double = 3600
        /// How long after issue `earliest_refresh_at` falls, in seconds.
        public var earliestRefreshAfter: Double = 3240
        /// Sign the ID tokens with a bad signature.
        public var tamperIDToken = false
        /// The `iss` of the ID tokens, when it should differ from the issuer.
        public var idTokenIssuer: String?
        /// The ChatGPT plan the ID token says the account has, such as `free` or `plus`.
        public var planType: String?
        /// Replaces entries of the sign-in configuration.
        public var discoveryOverrides: [String: String] = [:]
        /// Held until a test opens it, before the refresh grant answers.
        public var refreshGate: StubNetwork.Gate?
    }

    /// A model the fake lists.
    public struct Model: Sendable {
        /// The slug requests name it by.
        public let slug: String
        /// The name shown to the user.
        public let name: String
        /// The context window, in tokens.
        public let window: Int
        /// `list` for a model people can choose, `hide` for one they can't.
        public let visibility: String

        /// Creates a model.
        public init(_ slug: String, _ name: String, _ window: Int, visibility: String = "list") {
            self.slug = slug
            self.name = name
            self.window = window
            self.visibility = visibility
        }
    }

    private struct State {
        var behavior = Behavior()
        var tokensIssued = 0
        var exchanges = 0
        var refreshes = 0
        var revokedTokens: [String] = []
        var currentRefreshToken: String?
        var refreshTokensUsed: [String] = []
        var issued: [String] = []
    }

    /// The identity provider that signs the ID tokens.
    public let identity = FakeIdentityProvider(issuer: "https://auth.openai.com")
    /// Every request received, in order.
    public let recorder = StubNetwork.Recorder()
    private let state = Mutex(State())
    private let now: @Sendable () -> Date

    /// Creates the fake. `now` is the clock the account under test uses.
    public init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    /// Changes how the fake answers.
    public func configure(_ change: (inout Behavior) -> Void) {
        state.withLock { change(&$0.behavior) }
    }

    /// The `client_id` the fake issues now.
    public var currentClientID: String { state.withLock { $0.behavior.clientID } }

    /// The code exchanges received.
    public var exchangeCount: Int { state.withLock { $0.exchanges } }
    /// The refresh requests received.
    public var refreshCount: Int { state.withLock { $0.refreshes } }
    /// The refresh tokens that were revoked.
    public var revokedTokens: [String] { state.withLock { $0.revokedTokens } }
    /// Every access, refresh and ID token the fake has issued, for checking that none leaks.
    public var issuedSecrets: [String] { state.withLock { $0.issued } }
    /// The refresh tokens sent to the refresh grant, in order.
    public var refreshTokensUsed: [String] { state.withLock { $0.refreshTokensUsed } }

    /// A session served by the fake.
    public var session: URLSession {
        StubNetwork.session(
            recorder: recorder,
            gated: { [self] request in
                let (response, data) = try answer(request)
                let isRefresh =
                    request.url?.path == "/oauth/token" && Self.form(request)["grant_type"] == "refresh_token"
                return StubNetwork.GatedReply(
                    response, chunks: [data], gate: isRefresh ? state.withLock { $0.behavior.refreshGate } : nil)
            })
    }

    /// The query items of a sign-in address, by name.
    public static func parameters(of url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.compactMap { item in item.value.map { (item.name, $0) } }) { first, _ in first }
    }

    private func respond(_ request: URLRequest, status: Int = 200, json: Any) throws -> (HTTPURLResponse, Data) {
        let data = try JSONSerialization.data(withJSONObject: json)
        let response = HTTPURLResponse(
            url: request.url ?? URL(fileURLWithPath: "/"), statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"])
        return (response ?? HTTPURLResponse(), data)
    }

    private func answer(_ request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let behavior = state.withLock { $0.behavior }
        if behavior.offline { throw URLError(.notConnectedToInternet) }
        guard let url = request.url else { throw URLError(.badURL) }
        switch (url.host, url.path) {
        case ("auth.openai.com", "/.well-known/openid-configuration"):
            var object: [String: String] = [
                "issuer": "https://auth.openai.com",
                "authorization_endpoint": "https://auth.openai.com/oauth/authorize",
                "token_endpoint": "https://auth.openai.com/oauth/token",
                "revocation_endpoint": "https://auth.openai.com/oauth/revoke",
                "jwks_uri": "https://auth.openai.com/.well-known/jwks.json",
            ]
            for (key, value) in behavior.discoveryOverrides { object[key] = value }
            return try respond(request, json: object)
        case (_, "/.well-known/jwks.json"):
            return (
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) ?? HTTPURLResponse(),
                identity.jwksData
            )
        case (_, "/oauth/token"):
            return try token(request, behavior)
        case (_, "/oauth/revoke"):
            let form = Self.form(request)
            state.withLock { $0.revokedTokens.append(form["token"] ?? "") }
            return try respond(request, status: behavior.revocationStatus, json: [String: String]())
        case ("api.openai.com", "/v1/models"):
            return try models(request, behavior)
        case ("api.openai.com", "/v1/responses"):
            // A recorded answer to a turn: the reminder is set.
            return (
                HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])
                    ?? HTTPURLResponse(), try ChatGPTFixtures.data("milk-turn2.sse")
            )
        default:
            return try respond(request, status: 404, json: ["error": "not_found"])
        }
    }

    private func token(_ request: URLRequest, _ behavior: Behavior) throws -> (HTTPURLResponse, Data) {
        let form = Self.form(request)
        let grant = form["grant_type"] ?? ""
        if grant == "authorization_code" {
            state.withLock { $0.exchanges += 1 }
            if let code = behavior.exchangeError { return try respond(request, status: 400, json: ["error": code]) }
        } else {
            state.withLock {
                $0.refreshes += 1
                $0.refreshTokensUsed.append(form["refresh_token"] ?? "")
            }
            if let code = behavior.refreshError { return try respond(request, status: 400, json: ["error": code]) }
            if behavior.refreshStatus != 200 {
                return try respond(request, status: behavior.refreshStatus, json: ["error": "server_error"])
            }
        }
        let number = state.withLock { state -> Int in
            state.tokensIssued += 1
            return state.tokensIssued
        }
        let issued = now()
        let idToken = identity.idToken(
            subject: behavior.subject, email: behavior.email, audience: [behavior.clientID, "other-audience"],
            nonce: behavior.nonce, expiresAt: issued.addingTimeInterval(behavior.expiresIn),
            issuer: behavior.idTokenIssuer, tamper: behavior.tamperIDToken, planType: behavior.planType)
        let refresh = "refresh-\(number)"
        state.withLock {
            $0.currentRefreshToken = refresh
            $0.issued += ["access-\(number)", refresh, idToken]
        }
        let body: [String: Any] = [
            "access_token": "access-\(number)", "refresh_token": refresh, "id_token": idToken,
            "token_type": "Bearer", "expires_in": behavior.expiresIn, "scope": behavior.scope,
            "earliest_refresh_at": Int(issued.timeIntervalSince1970 + behavior.earliestRefreshAfter),
        ]
        return try respond(request, json: body)
    }

    private func models(_ request: URLRequest, _ behavior: Behavior) throws -> (HTTPURLResponse, Data) {
        let bearer = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
        if let bearer, behavior.rejectedAccessTokens.contains(bearer) {
            return try respond(request, status: 401, json: ["error": ["code": "token_revoked"]])
        }
        if behavior.modelsStatus != 200 {
            return try respond(
                request, status: behavior.modelsStatus, json: ["error": ["code": behavior.modelsError ?? "error"]])
        }
        let list = behavior.models.map { model -> [String: Any] in
            [
                "slug": model.slug, "display_name": model.name, "context_window": model.window,
                "visibility": model.visibility,
            ]
        }
        return try respond(request, json: ["models": list])
    }

    private static func form(_ request: URLRequest) -> [String: String] {
        let text = request.httpBody.map { (String(bytes: $0, encoding: .utf8) ?? "") } ?? ""
        var result: [String: String] = [:]
        for pair in text.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            result[parts[0].removingPercentEncoding ?? parts[0]] = parts[1].removingPercentEncoding ?? parts[1]
        }
        return result
    }
}
