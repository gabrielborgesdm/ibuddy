import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("ChatGPT renewal")
struct ChatGPTRenewalTests {
    private func holdsNoTokens(_ keychain: InMemoryKeychain) -> Bool {
        let strings = keychain.storedStrings
        return !strings.contains { $0.hasPrefix("refresh-") || $0.contains("access-") }
    }

    @Test(.spec("chatgpt-sign-in/expired-access-token-is-renewed"))
    func expiredAccessTokenIsRenewed() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        #expect(try await harness.account.accessToken() == "access-1", "A fresh token is used as it is")
        #expect(harness.openai.refreshCount == 0)

        harness.clock.advance(3600 + 120)  // more than an hour after sign-in
        let renewed = try await harness.account.accessToken()

        #expect(renewed == "access-2", "The session is renewed before the request")
        #expect(harness.openai.refreshTokensUsed == ["refresh-1"])
        #expect(try await harness.account.accessToken() == "access-2", "The renewed token is stored")
        #expect(harness.openai.refreshCount == 1)
        harness.clock.advance(3600)
        _ = try await harness.account.accessToken()
        #expect(
            harness.openai.refreshTokensUsed == ["refresh-1", "refresh-2"],
            "The rotated refresh token is the one used next")
    }

    @Test("a token near its end is renewed with the margin, but never before earliest_refresh_at")
    func marginAndEarliestRefresh() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        harness.openai.configure { $0.earliestRefreshAfter = 3500 }
        try await harness.signIn()

        harness.clock.advance(3400)  // 200 s left, inside the 5-minute margin, but before earliest_refresh_at
        #expect(try await harness.account.accessToken() == "access-1")
        #expect(harness.openai.refreshCount == 0)

        harness.clock.advance(150)  // past earliest_refresh_at
        #expect(try await harness.account.accessToken() == "access-2")
        #expect(harness.openai.refreshCount == 1)
    }

    @Test(.spec("chatgpt-sign-in/two-turns-renew-at-the-same-time"))
    func twoTurnsRenewAtTheSameTime() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        let gate = StubNetwork.Gate()
        harness.openai.configure { $0.refreshGate = gate }
        harness.clock.advance(3600 + 120)

        let first = Task { try await harness.account.accessToken() }
        for _ in 0..<500 where gate.waiting == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let second = Task { try await harness.account.accessToken() }
        for _ in 0..<500 where await harness.account.renewalJoins == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await harness.account.renewalJoins == 1, "The second turn joined the renewal before it finished")
        gate.open()

        #expect(try await first.value == "access-2")
        #expect(try await second.value == "access-2")
        #expect(harness.openai.refreshCount == 1, "The session is renewed once, and both turns use the result")
    }

    @Test("a rejected token is renewed even before earliest_refresh_at, and turns rejected together share it")
    func renewAfterRejection() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()

        let renewed = try await harness.account.renewAfterRejection(of: "access-1")
        let again = try await harness.account.renewAfterRejection(of: "access-1")

        #expect(renewed == "access-2")
        #expect(again == "access-2", "A turn rejected with the old token gets the one already renewed")
        #expect(harness.openai.refreshCount == 1)
        let reRejected = try await harness.account.renewAfterRejection(of: "access-2")
        #expect(reRejected == "access-3", "The stored token itself being rejected renews again")
    }

    @Test(.spec("chatgpt-sign-in/refresh-token-expired"))
    func refreshTokenExpired() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        harness.preferences.defaultProviderID = .chatGPT
        harness.openai.configure { $0.refreshError = "refresh_token_expired" }
        harness.clock.advance(3600 + 120)

        await #expect(throws: ProviderError.unavailable(.signedOut)) { try await harness.account.accessToken() }

        #expect(holdsNoTokens(harness.keychain), "The stored session is deleted")
        #expect(await harness.account.state == .signedOut(endedBecause: .signedOut), "Settings says to sign in again")
        #expect(harness.preferences.defaultProviderID == .chatGPT, "ChatGPT stays the default provider")
        #expect(await harness.account.missingSessionReason() == .signedOut)
    }

    @Test("every code that means 'sign in again' ends the session")
    func terminalCodes() async throws {
        for code in [
            "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
            "refresh_token_invalidated", "refresh_token_reused",
        ] {
            let harness = ChatGPTHarness()
            defer { harness.close() }
            try await harness.signIn()
            harness.openai.configure { $0.refreshError = code }
            harness.clock.advance(3600 + 120)
            await #expect(throws: ProviderError.unavailable(.signedOut), "\(code)") {
                try await harness.account.accessToken()
            }
            #expect(holdsNoTokens(harness.keychain), "\(code)")
        }
    }

    @Test(.spec("chatgpt-sign-in/renewal-fails-while-offline"))
    func renewalFailsWhileOffline() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        harness.openai.configure { $0.offline = true }
        harness.clock.advance(3600 + 120)

        await #expect(throws: ProviderError.network) { try await harness.account.accessToken() }

        #expect(await harness.account.state == .signedIn(email: "ana@example.test"), "The session is kept")
        #expect(harness.keychain.storedStrings.contains("refresh-1"))
        harness.openai.configure { $0.offline = false }
        #expect(try await harness.account.accessToken() == "access-2", "The next try renews")
    }

    @Test("OpenAI being down keeps the session and says so")
    func serviceUnavailableKeepsTheSession() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        harness.openai.configure { $0.refreshStatus = 503 }
        harness.clock.advance(3600 + 120)

        await #expect(throws: ProviderError.unavailable(.serviceUnavailable)) {
            try await harness.account.accessToken()
        }
        #expect(await harness.account.state.isSignedIn)
    }

    @Test(.spec("security/sign-out-during-a-renewal"))
    func signOutDuringARenewal() async throws {
        // Once with a request that stops when cancelled, and once with an answer that arrives anyway.
        for shielded in [false, true] {
            let harness = ChatGPTHarness(shielded: shielded)
            defer { harness.close() }
            try await harness.signIn()
            let gate = StubNetwork.Gate()
            harness.openai.configure { $0.refreshGate = gate }
            harness.clock.advance(3600 + 120)
            let renewal = Task { try await harness.account.accessToken() }
            for _ in 0..<500 where gate.waiting == 0 { try await Task.sleep(for: .milliseconds(5)) }

            await harness.account.signOut()
            gate.open()
            let result = await Task { try await renewal.value }.result

            if case .success = result {
                Issue.record("The renewal handed out a token after sign-out (shielded: \(shielded))")
            }
            #expect(holdsNoTokens(harness.keychain), "Nothing the renewal received was stored (shielded: \(shielded))")
            #expect(await harness.account.state == .signedOut(endedBecause: nil))
            await #expect(throws: ProviderError.unavailable(.signedOut)) { try await harness.account.accessToken() }
        }
    }

    @Test(.spec("security/sign-out-during-a-renewal"))
    func signOutWhileTheRenewalIsStoringTokens() async throws {
        let pause = SecretWritePause(key: "refresh_token")
        let harness = ChatGPTHarness(pause: pause)
        defer { harness.close() }
        try await harness.signIn()
        harness.clock.advance(3600 + 120)
        pause.arm()
        let renewal = Task { try await harness.account.accessToken() }
        for _ in 0..<500 where !pause.reached { try await Task.sleep(for: .milliseconds(5)) }
        #expect(pause.reached, "The renewal reached its first Keychain write")

        await harness.account.signOut()
        pause.open()
        let result = await Task { try await renewal.value }.result

        if case .success = result { Issue.record("The renewal handed out a token after sign-out") }
        #expect(holdsNoTokens(harness.keychain), "A token written after the sign-out was deleted again")
        #expect(await harness.account.state == .signedOut(endedBecause: nil))
        await #expect(throws: ProviderError.unavailable(.signedOut)) { try await harness.account.accessToken() }
    }

    @Test("signing out while the sign-in is storing tokens leaves nothing behind")
    func signOutWhileSignInIsStoringTokens() async throws {
        let pause = SecretWritePause(key: "refresh_token")
        let harness = ChatGPTHarness(pause: pause)
        defer { harness.close() }
        let attempt = try await harness.begin()
        pause.arm()
        let signIn = Task { try await harness.account.completeSignIn(callback: harness.callback(for: attempt)) }
        for _ in 0..<500 where !pause.reached { try await Task.sleep(for: .milliseconds(5)) }
        #expect(pause.reached, "The sign-in reached its refresh-token write")

        await harness.account.signOut()
        pause.open()
        let result = await Task { try await signIn.value }.result

        if case .success = result { Issue.record("The sign-in succeeded after sign-out") }
        #expect(holdsNoTokens(harness.keychain))
        #expect(await harness.account.storedSession() == nil)
    }

    @Test("endSession deletes the session and records why")
    func endSession() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()

        await harness.account.endSession(.planNotEligible)

        #expect(holdsNoTokens(harness.keychain))
        #expect(await harness.account.state == .signedOut(endedBecause: .planNotEligible))
        #expect(await harness.account.missingSessionReason() == .planNotEligible)
        #expect(harness.openai.revokedTokens.isEmpty, "OpenAI refused the session, so there is nothing to revoke")
    }
}
