public import Foundation
public import IBuddyCore
internal import Synchronization

/// The user's ChatGPT account: sign-in, the stored session, renewal, the model list and sign-out.
///
/// It gives the ChatGPT provider an access token, and Settings the account to show. All of it runs in
/// one actor, so two turns that need a renewed token at the same moment share one renewal. Tokens are
/// kept in the Keychain only, and nothing here logs one.
public actor ChatGPTAccount: AccessTokenSource {
    enum Item {
        static let refreshToken = "refresh_token"
        static let accessToken = "access_token"
        static let idToken = "id_token"
        static let email = "email"
        static let clientID = "client_id"
        static let hostID = "host_id"
        static let account = "account"
    }

    /// What a sign-in in progress knows.
    ///
    /// Every value is used once.
    struct Attempt {
        let state: String
        let nonce: String
        let verifier: String
        let redirect: URL
        let clientID: String
        let usedStoredClient: Bool
        let discovery: Discovery
        let receiver: any CallbackReceiver
    }

    /// Sign-in endpoints that passed the host checks.
    struct Discovery: Sendable {
        let issuer: String
        let authorization: URL
        let token: URL
        let revocation: URL
        let jwks: URL
    }

    let http: any HTTPClient
    let secrets: any SecretStore
    let preferences: UserPreferences
    let configuration: ChatGPTConfiguration
    let logSink: any LogSink
    let now: @Sendable () -> Date
    let makeReceiver: @Sendable () -> any CallbackReceiver

    /// Bumped by sign-out, `endSession` and a new sign-in.
    ///
    /// A renewal that started before a bump stores nothing.
    var generation = 0
    var attempt: Attempt?
    var renewal: (id: UUID, task: Task<String, any Error>)?
    /// How many callers joined a renewal already running, rather than starting one.
    ///
    /// Tests wait on it.
    var renewalJoins = 0
    var discoveryCache: Discovery?
    var keyCache: [JSONWebKey] = []
    var preparing: Task<Void, Never>?
    var models: [RemoteModel] = []
    /// The models the last list held, readable from outside the actor for the provider.
    nonisolated let listing = Mutex<Listing>(Listing())
    var removedModel: String?
    var observers: [UUID: AsyncStream<ChatGPTSessionState>.Continuation] = [:]
    /// How many times `publish()` has run, so an observer's first state never overwrites a newer one.
    var publishes = 0

    /// Creates the account.
    ///
    /// - Parameters:
    ///   - http: Sends every request. Its logs must redact credentials.
    ///   - secrets: The Keychain store for this account, in a namespace plugins can't reach.
    ///   - preferences: Where the chosen model, the welcome flag and the end reason live.
    ///   - configuration: OpenAI's endpoints.
    ///   - logSink: Receives diagnostics. Never a token.
    ///   - now: The time, injected so tests can move it.
    ///   - makeReceiver: Makes the receiver for OpenAI's redirect.
    public init(
        http: any HTTPClient, secrets: any SecretStore, preferences: UserPreferences,
        configuration: ChatGPTConfiguration = ChatGPTConfiguration(), logSink: any LogSink = DiscardingLogSink(),
        now: @escaping @Sendable () -> Date = { Date() },
        makeReceiver: @escaping @Sendable () -> any CallbackReceiver
    ) {
        self.http = http
        self.secrets = secrets
        self.preferences = preferences
        self.configuration = configuration
        self.logSink = logSink
        self.now = now
        self.makeReceiver = makeReceiver
    }

    // MARK: State

    /// Where the account stands now.
    public var state: ChatGPTSessionState {
        get async {
            await prepare()
            guard let session = await storedSession() else {
                return .signedOut(endedBecause: preferences.chatGPTEndReason)
            }
            return .signedIn(email: session.email)
        }
    }

    /// The state now, and again after every change.
    public func stateUpdates() -> AsyncStream<ChatGPTSessionState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<ChatGPTSessionState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeObserver(id) }
        }
        let seen = publishes
        Task { await self.yieldFirstState(to: id, unlessPublishedSince: seen) }
        return stream
    }

    /// Gives a new observer the state, unless a later `publish()` already gave it a newer one.
    private func yieldFirstState(to id: UUID, unlessPublishedSince seen: Int) async {
        let current = await state
        guard publishes == seen else { return }
        observers[id]?.yield(current)
    }

    private func removeObserver(_ id: UUID) { observers[id] = nil }

    func publish() async {
        publishes += 1
        let current = await state
        for continuation in observers.values { continuation.yield(current) }
    }

    public func missingSessionReason() async -> UnavailableReason? {
        await prepare()
        guard await storedSession() == nil else { return nil }
        return preferences.chatGPTEndReason == .planNotEligible ? .planNotEligible : .signedOut
    }

    // MARK: Launch

    /// Runs the launch check once: a session left by an earlier install is deleted.
    ///
    /// The app group's defaults go with the app, but Keychain items stay. Without `chatgpt.installed`, any
    /// token found belongs to an install that no longer exists. Every public method calls this first, so
    /// nothing has to remember to.
    public func prepare() async {
        if let preparing { return await preparing.value }
        let launch = Task { await self.runLaunchCheck() }
        preparing = launch
        await launch.value
    }

    private func runLaunchCheck() async {
        guard !preferences.chatGPTInstalled else { return }
        if let leftover = await storedSession() {
            logSink.log(.info, "ChatGPT: signing out a session left by an earlier install")
            await deleteTokens()
            let discovery = try? await self.discovery()
            if let discovery { Task { await self.revoke(leftover, at: discovery.revocation) } }
        }
        preferences.chatGPTInstalled = true
    }

    // MARK: Sign-out

    /// Signs out: the session is deleted from the device, then revoked at OpenAI as well as it can be.
    ///
    /// It finishes on the device even when revoking fails. If ChatGPT was the default provider, the default is cleared.
    public func signOut() async {
        await prepare()
        let session = await storedSession()
        generation += 1
        renewal?.task.cancel()
        renewal = nil
        attempt = nil
        await deleteTokens()
        preferences.chatGPTEndReason = nil
        if preferences.defaultProviderID == .chatGPT { preferences.defaultProviderID = nil }
        models = []
        listing.withLock { $0.searchRefused = [] }
        await publish()
        guard let session else { return }
        let timeout = configuration.revocationTimeout
        await Self.withTimeout(timeout) { [self] in
            if let discovery = try? await self.discovery() { await self.revoke(session, at: discovery.revocation) }
        }
    }

    public func endSession(_ reason: UnavailableReason) async {
        await prepare()
        generation += 1
        renewal?.task.cancel()
        renewal = nil
        await deleteTokens()
        preferences.chatGPTEndReason = reason
        await publish()
    }

    /// Deletes the tokens and the email.
    ///
    /// The registration and device id stay: they aren't credentials.
    func deleteTokens() async {
        for key in [Item.refreshToken, Item.accessToken, Item.idToken, Item.email] {
            do {
                try await secrets.setSecret(nil, forKey: key)
            } catch {
                logSink.log(.error, "ChatGPT: couldn't delete the stored '\(key)'")
            }
        }
    }

    func revoke(_ session: StoredSession, at url: URL) async {
        do {
            let (status, _) = try await postForm(
                url, ["token": session.refreshToken, "token_type_hint": "refresh_token", "client_id": session.clientID])
            logSink.log(.debug, "ChatGPT: revocation answered \(status)")
        } catch {
            logSink.log(.debug, "ChatGPT: revocation didn't go through")
        }
    }

    /// Runs `operation` and stops waiting for it after `seconds`.
    static func withTimeout(_ seconds: Double, _ operation: @escaping @Sendable () async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await operation() }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)) }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: Storage

    func storedSession() async -> StoredSession? {
        guard let refresh = try? await secrets.secret(forKey: Item.refreshToken),
            let clientID = try? await secrets.secret(forKey: Item.clientID)
        else { return nil }
        let email = (try? await secrets.secret(forKey: Item.email)) ?? nil
        let access = (try? await secrets.secret(forKey: Item.accessToken)).flatMap { $0 }
            .flatMap { text -> StoredAccessToken? in
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .secondsSince1970
                return try? decoder.decode(StoredAccessToken.self, from: Data(text.utf8))
            }
        return StoredSession(
            refreshToken: refresh, clientID: clientID, accessToken: access?.token,
            accessExpiry: access?.expiresAt ?? .distantPast, earliestRefresh: access?.earliestRefreshAt, email: email)
    }

    func writeAccessToken(_ response: TokenResponse) async throws {
        let item = StoredAccessToken(
            token: response.accessToken, expiresAt: now().addingTimeInterval(response.expiresIn ?? 3600),
            earliestRefreshAt: response.earliestRefreshDate)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try await secrets.setSecret(
            (String(bytes: try encoder.encode(item), encoding: .utf8) ?? ""), forKey: Item.accessToken)
    }

    // MARK: Network

    /// Posts a form, and returns the status and body.
    func postForm(_ url: URL, _ fields: [String: String]) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(Self.formEncoded(fields).utf8)
        let (data, response) = try await http.send(request)
        return (response.statusCode, data)
    }

    static func formEncoded(_ fields: [String: String]) -> String {
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.sorted { $0.key < $1.key }
            .map { key, value in
                "\(key.addingPercentEncoding(withAllowedCharacters: unreserved) ?? key)="
                    + "\(value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value)"
            }
            .joined(separator: "&")
    }

    /// The `error` code of an OAuth or API error body, and `error.code` when it is nested.
    static func errorCode(in body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        if let code = object["error"] as? String { return code }
        if let nested = object["error"] as? [String: Any] { return nested["code"] as? String }
        return nil
    }

    /// The sign-in endpoints, read once and kept for the life of the app.
    ///
    /// The document is used only if its issuer is OpenAI's and every endpoint is HTTPS on OpenAI's sign-in host.
    func discovery() async throws -> Discovery {
        if let discoveryCache { return discoveryCache }
        guard let url = configuration.discoveryURL else { throw ChatGPTSignInError.failed }
        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await http.send(URLRequest(url: url))
        } catch {
            throw error is URLError ? ChatGPTSignInError.offline : ChatGPTSignInError.failed
        }
        guard response.statusCode == 200,
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw ChatGPTSignInError.failed }
        func endpoint(_ key: String) -> URL? {
            guard let text = object[key] as? String, let url = URL(string: text),
                url.scheme == "https", url.host?.lowercased() == configuration.signInHost
            else { return nil }
            return url
        }
        guard object["issuer"] as? String == configuration.issuer,
            let authorization = endpoint("authorization_endpoint"), let token = endpoint("token_endpoint"),
            let revocation = endpoint("revocation_endpoint"), let jwks = endpoint("jwks_uri")
        else {
            logSink.log(.error, "ChatGPT: the sign-in configuration was refused")
            throw ChatGPTSignInError.configurationRefused
        }
        let checked = Discovery(
            issuer: configuration.issuer, authorization: authorization, token: token, revocation: revocation, jwks: jwks
        )
        discoveryCache = checked
        return checked
    }
}

extension ChatGPTAccount {
    /// What the provider needs to know about the model list without waiting on the account.
    struct Listing: Sendable {
        var ids: Set<String> = []
        var windows: [String: Int] = [:]
        /// Models OpenAI refused during a turn, though the list holds them.
        ///
        /// They stay refused until relaunch.
        var rejected: Set<String> = []
        /// Models OpenAI refused web search for, on this account.
        ///
        /// They answer without search until relaunch, sign-out or a sign-in with another account.
        var searchRefused: Set<String> = []
    }
}
