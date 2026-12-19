import Foundation
import IBuddyCore
import IBuddyProviders
import IBuddyTestSupport
import Security
import Synchronization
import Testing

@testable import IBuddyServices

/// A stand-in for the Security framework that keeps items in memory and remembers how each was added.
final class RecordingSecurityItems: SecurityItems {
    private struct Key: Hashable {
        let service: String
        let account: String
    }

    /// How an item was added.
    struct Added: Sendable {
        let accessible: String?
        let usesDataProtection: Bool
    }

    private struct State {
        var data: [Key: Data] = [:]
        var added: [Added] = []
    }

    private let state = Mutex(State())

    /// The attributes of every item that was added, as the Security framework received them.
    var added: [Added] { state.withLock { $0.added } }

    private func key(_ query: [String: Any]) -> Key {
        Key(
            service: query[kSecAttrService as String] as? String ?? "",
            account: query[kSecAttrAccount as String] as? String ?? "")
    }

    func copyMatching(_ query: CFDictionary, _ result: inout CFTypeRef?) -> OSStatus {
        let query = query as? [String: Any] ?? [:]
        let found = state.withLock { $0.data[key(query)] }
        guard let found else { return errSecItemNotFound }
        result = found as CFData
        return errSecSuccess
    }

    func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus {
        let query = query as? [String: Any] ?? [:]
        let attributes = attributes as? [String: Any] ?? [:]
        let itemKey = key(query)
        let data = attributes[kSecValueData as String] as? Data
        return state.withLock { state in
            guard state.data[itemKey] != nil, let data else { return errSecItemNotFound }
            state.data[itemKey] = data
            return errSecSuccess
        }
    }

    func add(_ attributes: CFDictionary) -> OSStatus {
        let attributes = attributes as? [String: Any] ?? [:]
        let item = Added(
            accessible: attributes[kSecAttrAccessible as String] as? String,
            usesDataProtection: attributes[kSecUseDataProtectionKeychain as String] as? Bool == true)
        let data = attributes[kSecValueData as String] as? Data
        let itemKey = key(attributes)
        return state.withLock { state in
            state.added.append(item)
            state.data[itemKey] = data
            return errSecSuccess
        }
    }

    func delete(_ query: CFDictionary) -> OSStatus {
        let query = query as? [String: Any] ?? [:]
        let itemKey = key(query)
        return state.withLock { state in
            state.data[itemKey] = nil
            return errSecSuccess
        }
    }
}

@Suite("ChatGPT session in the Keychain")
struct ChatGPTKeychainTests {
    @Test(.spec("chatgpt-sign-in/siri-uses-chatgpt-while-the-iphone-is-locked"))
    func everyItemIsReadableAfterTheFirstUnlock() async throws {
        let items = RecordingSecurityItems()
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let account = ChatGPTAccount(
            http: URLSessionHTTPClient(session: harness.session, logSink: harness.log),
            secrets: KeychainSecretStore(
                keychain: SystemKeychain(items: items), namespace: "chatgpt", servicePrefix: "dev.ibuddy.app-secrets"),
            preferences: harness.preferences, logSink: harness.log, now: { harness.clock.now },
            makeReceiver: { FakeReceiver() })
        let attempt = try await account.beginSignIn()
        harness.openai.configure { $0.nonce = FakeOpenAI.parameters(of: attempt.authorizeURL)["nonce"] ?? "" }
        try await account.completeSignIn(callback: harness.callback(for: attempt))

        // Later, from Siri with the phone locked: the token has expired, so it is renewed and stored again.
        harness.clock.advance(3600 + 120)
        let renewed = try await account.accessToken()

        #expect(renewed == "access-2", "The session was read and renewed")
        let added = items.added
        #expect(added.count >= 5, "The session's items were written")
        for attributes in added {
            #expect(
                attributes.accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String,
                "Readable while locked, and never moved to another device")
            #expect(attributes.usesDataProtection)
        }
    }
}

@Suite("ChatGPT secrets and logs")
struct ChatGPTLogTests {
    @Test(.spec("security/tokens-are-not-logged"))
    func tokensAreNotLogged() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let attempt = try await harness.begin()
        try await harness.account.completeSignIn(callback: harness.callback(for: attempt, code: "AUTH-CODE-123"))
        harness.clock.advance(3600 + 120)
        let renewed = try await harness.account.accessToken()
        // A turn, through the provider and a logging client.
        let provider = ChatGPTProvider(
            http: URLSessionHTTPClient(session: harness.session, logSink: harness.log), tokens: harness.account,
            model: { "gpt-6-luna" })
        var answer = ""
        for try await event in provider.stream(ChatRequest(turnID: UUID(), messages: [.user("buy milk")])) {
            if case .text(let text) = event { answer += text }
        }
        #expect(!answer.isEmpty, "The turn was answered")
        #expect(
            harness.openai.recorder.requests.contains {
                $0.url?.path == "/v1/responses" && $0.value(forHTTPHeaderField: "Authorization") == "Bearer \(renewed)"
            }, "The turn carried the access token")
        await harness.account.signOut()

        let secrets = harness.openai.issuedSecrets + ["AUTH-CODE-123", renewed]
        #expect(secrets.count >= 6, "Every access, refresh and ID token, and the code, were in play")
        #expect(!harness.log.messages.isEmpty, "Logging was enabled")
        for secret in secrets {
            #expect(!harness.log.contains(secret), "No log entry contains a token or the code")
        }
        let urls = harness.openai.recorder.requests.compactMap { $0.url?.absoluteString.removingPercentEncoding }
        #expect(!urls.contains { $0.contains("access-") || $0.contains("refresh-") }, "Tokens aren't in URLs")
    }

    @Test(.spec("security/access-token-only-to-the-api-host"))
    func accessTokenOnlyToTheAPIHost() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        let token = try await harness.account.accessToken()
        let provider = ChatGPTProvider(
            http: URLSessionHTTPClient(session: harness.session, logSink: harness.log), tokens: harness.account,
            model: { "gpt-6-luna" })
        // A plugin's own client, on the same network, with its own key.
        let plugin = URLSessionHTTPClient(session: harness.session, logSink: harness.log)

        async let turn: Void = {
            for try await _ in provider.stream(ChatRequest(turnID: UUID(), messages: [.user("buy milk")])) {}
        }()
        var pluginRequest = URLRequest(url: try #require(URL(string: "https://plugin.example.com/data")))
        pluginRequest.setValue("Bearer plugin-key", forHTTPHeaderField: "Authorization")
        _ = try await plugin.send(pluginRequest)
        try await turn

        let requests = harness.openai.recorder.requests
        let carrying = requests.filter { $0.value(forHTTPHeaderField: "Authorization")?.contains(token) == true }
        #expect(!carrying.isEmpty, "The turn sent the access token")
        #expect(
            carrying.allSatisfy { $0.url?.host == "api.openai.com" && $0.url?.scheme == "https" },
            "Only requests to OpenAI's API host carry it")
        #expect(requests.contains { $0.url?.host == "plugin.example.com" }, "The plugin's request went out")
    }
}
