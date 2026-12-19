import CryptoKit
import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("ChatGPT sign-in")
struct ChatGPTSignInTests {
    /// Whatever the keychain holds, there is no session in it.
    ///
    /// The device id isn't a credential.
    private func holdsNoSession(_ keychain: InMemoryKeychain) -> Bool {
        keychain.storedStrings.allSatisfy { $0.hasPrefix("urn:uuid:") }
    }

    @Test("a first sign-in asks the way OpenAI documents, stores the session and picks the newest model")
    func firstSignIn() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }

        let attempt = try await harness.begin()
        let parameters = FakeOpenAI.parameters(of: attempt.authorizeURL)
        #expect(attempt.authorizeURL.host == "auth.openai.com")
        #expect(parameters["client_id"] == "dynamic_agent_client")
        #expect(parameters["agent_name_hint"] == "IBuddy")
        #expect(parameters["response_type"] == "code")
        #expect(parameters["code_challenge_method"] == "S256")
        #expect(parameters["resource"] == "https://api.openai.com/v1")
        #expect(parameters["redirect_uri"] == "http://127.0.0.1:49152/auth/callback")
        #expect(parameters["ext_agent_host_id"]?.hasPrefix("urn:uuid:") == true)
        #expect(parameters["scope"]?.contains("chatgpt.tokens.use.direct") == true)
        for name in ["state", "nonce", "code_challenge"] { #expect(parameters[name]?.isEmpty == false) }

        try await harness.account.completeSignIn(callback: harness.callback(for: attempt))

        #expect(await harness.account.state == .signedIn(email: "ana@example.test"))
        #expect(harness.preferences.chatGPTModel == "gpt-6-luna", "The newest listed gpt- model is the default")
        #expect(
            await harness.account.availableModels().map(\.id) == ["gpt-5.6-luna", "gpt-6-luna"],
            "Hidden models are left out")
        #expect(await harness.account.availableModels().last?.contextWindow == 272_000)
        #expect(harness.account.contextWindow(for: "gpt-6-luna") == 272_000, "Each model has its own window")
        #expect(harness.account.contextWindow(for: "gpt-unknown") == nil)
        #expect(harness.account.isOffered("gpt-5.6-luna") && !harness.account.isOffered("gpt-unknown"))
        let exchange = try #require(harness.openai.recorder.requests.first { $0.url?.path == "/oauth/token" })
        let body = (String(bytes: exchange.httpBody ?? Data(), encoding: .utf8) ?? "")
        let verifier = try #require(body.split(separator: "&").first { $0.hasPrefix("code_verifier=") }?.dropFirst(14))
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        #expect(challenge == parameters["code_challenge"], "The verifier sent matches the challenge asked with")
    }

    @Test(.spec("security/mismatched-state-is-rejected"))
    func mismatchedStateIsRejected() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let attempt = try await harness.begin()

        await #expect(throws: ChatGPTSignInError.rejected) {
            try await harness.account.completeSignIn(callback: harness.callback(for: attempt, state: "not-the-state"))
        }

        #expect(harness.openai.exchangeCount == 0, "The code isn't exchanged")
        #expect(holdsNoSession(harness.keychain))
        #expect(await harness.account.state == .signedOut(endedBecause: nil))
    }

    @Test(.spec("security/id-token-with-the-wrong-nonce-is-rejected"))
    func idTokenWithTheWrongNonceIsRejected() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let attempt = try await harness.begin()
        harness.openai.configure { $0.nonce = "a-nonce-nobody-sent" }

        await #expect(throws: ChatGPTSignInError.rejected) {
            try await harness.account.completeSignIn(callback: harness.callback(for: attempt))
        }

        #expect(harness.openai.exchangeCount == 1)
        #expect(holdsNoSession(harness.keychain), "The tokens are discarded")
        #expect(await harness.account.state == .signedOut(endedBecause: nil))
    }

    private func idTokenIsRejected(_ change: (inout FakeOpenAI.Behavior) -> Void) async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let attempt = try await harness.begin()
        harness.openai.configure(change)
        await #expect(throws: ChatGPTSignInError.rejected) {
            try await harness.account.completeSignIn(callback: harness.callback(for: attempt))
        }
        #expect(holdsNoSession(harness.keychain))
    }

    @Test("an ID token with a bad signature or another issuer is rejected")
    func badIDTokens() async throws {
        try await idTokenIsRejected { $0.tamperIDToken = true }
        try await idTokenIsRejected { $0.idTokenIssuer = "https://evil.example.com" }
    }

    @Test(.spec("security/callback-with-no-sign-in-in-progress"))
    func callbackWithNoSignInInProgress() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let stray = try #require(
            URL(string: "http://127.0.0.1:49152/auth/callback?code=x&state=y&iss=https://auth.openai.com"))

        await #expect(throws: ChatGPTSignInError.noSignInInProgress) {
            try await harness.account.completeSignIn(callback: stray)
        }

        #expect(harness.openai.recorder.requests.isEmpty, "Nothing is exchanged or fetched")
        #expect(harness.keychain.isEmpty)
    }

    @Test("an attempt can be answered once")
    func attemptIsSingleUse() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let attempt = try await harness.begin()
        let callback = harness.callback(for: attempt)
        try await harness.account.completeSignIn(callback: callback)

        await #expect(throws: ChatGPTSignInError.noSignInInProgress) {
            try await harness.account.completeSignIn(callback: callback)
        }
        #expect(harness.openai.exchangeCount == 1)
    }

    @Test("a callback from another issuer is rejected, and a declined one says so")
    func issuerAndDecline() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }

        var attempt = try await harness.begin()
        await #expect(throws: ChatGPTSignInError.rejected) {
            try await harness.account.completeSignIn(
                callback: harness.callback(for: attempt, issuer: "https://evil.example.com"))
        }
        attempt = try await harness.begin()
        await #expect(throws: ChatGPTSignInError.rejected, "A callback with no issuer is rejected") {
            try await harness.account.completeSignIn(callback: harness.callback(for: attempt, issuer: nil))
        }
        #expect(!harness.keychain.storedStrings.contains { $0.hasPrefix("refresh-") }, "Nothing was stored")
        attempt = try await harness.begin()
        await #expect(throws: ChatGPTSignInError.declined) {
            try await harness.account.completeSignIn(
                callback: harness.callback(for: attempt, error: "access_denied", code: nil))
        }
        attempt = try await harness.begin()
        await #expect(throws: ChatGPTSignInError.failed) {
            try await harness.account.completeSignIn(
                callback: harness.callback(for: attempt, error: "server_error", code: nil))
        }

        #expect(harness.openai.exchangeCount == 0)
        #expect(holdsNoSession(harness.keychain))
    }

    @Test(.spec("security/sign-in-configuration-pointing-elsewhere-is-refused"))
    func configurationPointingElsewhereIsRefused() async throws {
        let bad: [[String: String]] = [
            ["token_endpoint": "https://evil.example.com/oauth/token"],
            ["revocation_endpoint": "https://evil.example.com/oauth/revoke"],
            ["jwks_uri": "https://evil.example.com/keys"],
            ["authorization_endpoint": "http://auth.openai.com/oauth/authorize"],
            ["issuer": "https://evil.example.com"],
        ]
        for overrides in bad {
            let harness = ChatGPTHarness()
            defer { harness.close() }
            harness.openai.configure { $0.discoveryOverrides = overrides }

            await #expect(throws: ChatGPTSignInError.configurationRefused, "\(overrides)") { try await harness.begin() }

            #expect(harness.requestedHosts.allSatisfy { $0 == "auth.openai.com" }, "Nothing was sent to \(overrides)")
            #expect(holdsNoSession(harness.keychain))
        }
    }

    @Test(.spec("chatgpt-sign-in/plan-usage-not-granted"))
    func planUsageNotGranted() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        harness.openai.configure { $0.scope = "openid profile email offline_access" }
        let attempt = try await harness.begin()

        await #expect(throws: ChatGPTSignInError.planUsageNotGranted) {
            try await harness.account.completeSignIn(callback: harness.callback(for: attempt))
        }

        #expect(holdsNoSession(harness.keychain), "No session is kept")
        #expect(await harness.account.state == .signedOut(endedBecause: nil))
        #expect(await harness.account.missingSessionReason() == .signedOut)
    }

    @Test(.spec("security/signing-in-again-reuses-the-registration"))
    func signingInAgainReusesTheRegistration() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let first = FakeOpenAI.parameters(of: try await harness.begin().authorizeURL)
        await harness.account.cancelSignIn()
        try await harness.signIn()
        await harness.account.signOut()

        let again = FakeOpenAI.parameters(of: try await harness.begin().authorizeURL)

        #expect(first["client_id"] == "dynamic_agent_client")
        #expect(again["client_id"] == "client-issued-1", "The registration OpenAI issued is used")
        #expect(again["agent_name_hint"] == nil, "IBuddy isn't registered a second time")
        #expect(again["ext_agent_host_id"] == first["ext_agent_host_id"], "The device id never changes")
    }

    @Test("a registration OpenAI refuses is cleared, and the next sign-in registers anew")
    func refusedRegistrationIsCleared() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        await harness.account.signOut()
        let attempt = try await harness.begin()
        harness.openai.configure { $0.exchangeError = "invalid_grant" }

        await #expect(throws: ChatGPTSignInError.registrationRefused) {
            try await harness.account.completeSignIn(callback: harness.callback(for: attempt))
        }
        harness.openai.configure { $0.exchangeError = nil }
        let next = FakeOpenAI.parameters(of: try await harness.begin().authorizeURL)

        #expect(next["client_id"] == "dynamic_agent_client")
        #expect(next["agent_name_hint"] == "IBuddy")
    }

    @Test(.spec("chatgpt-sign-in/sign-in-while-offline"))
    func offlineExchange() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        let attempt = try await harness.begin()
        harness.openai.configure { $0.offline = true }

        await #expect(throws: ChatGPTSignInError.offline) {
            try await harness.account.completeSignIn(callback: harness.callback(for: attempt))
        }
        #expect(holdsNoSession(harness.keychain))
    }

    @Test("a new attempt ends the old one, and the receiver stops after the callback")
    func attemptsAndReceivers() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        _ = try await harness.begin()
        let second = try await harness.begin()
        #expect(harness.receivers.all.first?.stopCount == 1, "The first attempt's receiver was stopped")

        try await harness.account.completeSignIn(callback: harness.callback(for: second))
        #expect(harness.receivers.all.last?.stopCount == 1)
    }

    @Test("sign-ins started at the same time leave only the newest receiver running")
    func concurrentAttemptsLeaveOneReceiver() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }

        async let first = harness.account.beginSignIn()
        async let second = harness.account.beginSignIn()
        _ = try await (first, second)

        let running = harness.receivers.all.filter { $0.stopCount == 0 }
        #expect(harness.receivers.all.count == 2)
        #expect(running.count == 1, "Only the attempt that is current still listens")
    }
}
