import Foundation
import IBuddyCore
import IBuddyTestSupport
import Synchronization

@testable import IBuddyServices

/// A throwaway defaults suite, removed when the test ends.
struct ChatGPTTemporaryDefaults {
    let name = "tests.chatgpt.\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: name) ?? UserDefaults() }
    func remove() { UserDefaults().removePersistentDomain(forName: name) }
}

/// A wall clock a test moves by hand.
final class NowBox: Sendable {
    private let value = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
    var now: Date { value.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { value.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

/// A receiver that never opens a socket.
///
/// A test hands the account the callback address itself.
final class FakeReceiver: CallbackReceiver {
    private let state = Mutex((started: [String](), stopped: 0))
    var startedStates: [String] { state.withLock { $0.started } }
    var stopCount: Int { state.withLock { $0.stopped } }

    func start(state expected: String) async throws -> URL {
        state.withLock { $0.started.append(expected) }
        return URL(string: "http://127.0.0.1:49152/auth/callback") ?? URL(fileURLWithPath: "/")
    }

    func waitForCallback() async -> URL? { nil }

    func stop() async { state.withLock { $0.stopped += 1 } }
}

/// An HTTP client whose requests keep going when the caller is cancelled, as a response already on its way does.
struct ShieldedHTTPClient: HTTPClient {
    let inner: any HTTPClient

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.detached { try await inner.send(request) }.value
    }
}

/// Holds back the next write of a value under one key, so a test can run something while the account waits.
final class SecretWritePause: Sendable {
    private struct State {
        var armed = false
        var reached = false
        var open = false
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())
    let key: String

    init(key: String) { self.key = key }

    /// Holds back the next write under `key`.
    func arm() { state.withLock { $0.armed = true } }

    /// Whether a write has reached the pause.
    var reached: Bool { state.withLock { $0.reached } }

    /// Lets the held write go on.
    func open() {
        let waiter = state.withLock { value -> CheckedContinuation<Void, Never>? in
            value.open = true
            defer { value.waiter = nil }
            return value.waiter
        }
        waiter?.resume()
    }

    fileprivate func pauseIfArmed(_ written: String?, key: String) async {
        guard written != nil, key == self.key else { return }
        let hold = state.withLock { value -> Bool in
            guard value.armed, !value.open else { return false }
            value.armed = false
            value.reached = true
            return true
        }
        guard hold else { return }
        await withCheckedContinuation { continuation in
            let already = state.withLock { value -> Bool in
                if value.open { return true }
                value.waiter = continuation
                return false
            }
            if already { continuation.resume() }
        }
    }
}

/// A secret store that can hold back one write.
struct PausingSecretStore: SecretStore {
    let inner: any SecretStore
    let pause: SecretWritePause

    func secret(forKey key: String) async throws -> String? { try await inner.secret(forKey: key) }

    func setSecret(_ secret: String?, forKey key: String) async throws {
        await pause.pauseIfArmed(secret, key: key)
        try await inner.setSecret(secret, forKey: key)
    }
}

/// The receivers an account made, in order.
final class ReceiverLog: Sendable {
    private let storage = Mutex<[FakeReceiver]>([])
    var all: [FakeReceiver] { storage.withLock { $0 } }
    func add(_ receiver: FakeReceiver) { storage.withLock { $0.append(receiver) } }
}

/// An account wired to fakes: OpenAI, a Keychain, preferences and a clock.
struct ChatGPTHarness {
    let openai: FakeOpenAI
    let keychain: InMemoryKeychain
    let suite: ChatGPTTemporaryDefaults
    let preferences: UserPreferences
    let clock: NowBox
    let receivers = ReceiverLog()
    let account: ChatGPTAccount
    let session: URLSession
    let log: CapturingLogSink

    init(
        keychain: InMemoryKeychain = InMemoryKeychain(), suite: ChatGPTTemporaryDefaults = ChatGPTTemporaryDefaults(),
        clock: NowBox = NowBox(), openai: FakeOpenAI? = nil, session: URLSession? = nil, shielded: Bool = false,
        pause: SecretWritePause? = nil
    ) {
        self.keychain = keychain
        self.suite = suite
        self.clock = clock
        self.log = CapturingLogSink()
        let preferences = UserPreferences(defaults: suite.defaults)
        self.preferences = preferences
        let openai = openai ?? FakeOpenAI(now: { clock.now })
        self.openai = openai
        let session = session ?? openai.session
        self.session = session
        let receivers = receivers
        account = ChatGPTAccount(
            http: shielded
                ? ShieldedHTTPClient(inner: URLSessionHTTPClient(session: session, logSink: log))
                : URLSessionHTTPClient(session: session, logSink: log),
            secrets: Self.secrets(keychain: keychain, pause: pause),
            preferences: preferences, logSink: log, now: { clock.now },
            makeReceiver: {
                let receiver = FakeReceiver()
                receivers.add(receiver)
                return receiver
            })
    }

    private static func secrets(keychain: InMemoryKeychain, pause: SecretWritePause?) -> any SecretStore {
        let store = KeychainSecretStore(
            keychain: keychain, namespace: "chatgpt", servicePrefix: "dev.ibuddy.app-secrets")
        guard let pause else { return store }
        return PausingSecretStore(inner: store, pause: pause)
    }

    /// A callback address, as OpenAI would redirect to it.
    func callback(
        for attempt: SignInAttempt, state: String? = nil, issuer: String? = "https://auth.openai.com",
        error: String? = nil, code: String? = "code-1", clientID: String? = nil
    ) -> URL {
        let parameters = FakeOpenAI.parameters(of: attempt.authorizeURL)
        var items = [URLQueryItem(name: "state", value: state ?? parameters["state"])]
        if let code { items.append(URLQueryItem(name: "code", value: code)) }
        if let issuer { items.append(URLQueryItem(name: "iss", value: issuer)) }
        if let error { items.append(URLQueryItem(name: "error", value: error)) }
        items.append(URLQueryItem(name: "client_id", value: clientID ?? openai.currentClientID))
        var components = URLComponents(string: "http://127.0.0.1:49152/auth/callback")
        components?.queryItems = items
        return components?.url ?? URL(fileURLWithPath: "/")
    }

    /// Begins a sign-in, makes the fake echo its nonce, and returns the attempt.
    func begin() async throws -> SignInAttempt {
        let attempt = try await account.beginSignIn()
        let parameters = FakeOpenAI.parameters(of: attempt.authorizeURL)
        openai.configure { $0.nonce = parameters["nonce"] ?? "" }
        return attempt
    }

    /// A whole successful sign-in.
    func signIn() async throws {
        let attempt = try await begin()
        try await account.completeSignIn(callback: callback(for: attempt))
    }

    /// Every request URL that was sent, as text without queries.
    var requestedHosts: [String] { openai.recorder.requests.compactMap { $0.url?.host } }

    func close() { suite.remove() }
}
