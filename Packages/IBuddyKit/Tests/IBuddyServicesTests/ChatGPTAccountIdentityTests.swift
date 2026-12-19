import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("ChatGPT account and install")
struct ChatGPTAccountIdentityTests {
    /// Whatever the keychain holds, there is no session in it.
    ///
    /// The device id isn't a credential.
    private func holdsNoSession(_ keychain: InMemoryKeychain) -> Bool {
        keychain.storedStrings.allSatisfy { $0.hasPrefix("urn:uuid:") }
    }

    @Test(
        .spec("chatgpt-sign-in/signing-in-with-a-different-account"),
        .spec("chatgpt-sign-in/welcome-sheet-after-the-first-sign-in"))
    func accountChange() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        await harness.account.chooseModel("gpt-5.6-luna")
        await harness.account.acceptWelcome()
        await harness.account.signOut()

        try await harness.signIn()
        #expect(harness.preferences.chatGPTModel == "gpt-5.6-luna", "The same account keeps its model")
        #expect(harness.preferences.chatGPTWelcomeShown)
        await harness.account.signOut()

        harness.openai.configure {
            $0.subject = "user-2"
            $0.email = "bo@example.test"
        }
        try await harness.signIn()
        #expect(await harness.account.state == .signedIn(email: "bo@example.test"))
        #expect(harness.preferences.chatGPTModel == "gpt-6-luna", "The new account gets its own default")
        #expect(harness.preferences.chatGPTWelcomeShown == false, "The welcome sheet comes back")
    }

    @Test(.spec("providers/another-account-gets-web-search-again"))
    func anotherAccountGetsWebSearchAgain() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        let account = harness.account
        #expect(account.allowsWebSearch("gpt-6-luna"), "Search is offered until OpenAI refuses it")

        account.webSearchRefused("gpt-6-luna")
        #expect(!account.allowsWebSearch("gpt-6-luna"))
        #expect(account.allowsWebSearch("gpt-6-sol"), "Only the refused model loses it")

        try await harness.signIn()
        #expect(!account.allowsWebSearch("gpt-6-luna"), "Signing in again with the same account keeps the refusal")

        harness.openai.configure {
            $0.subject = "user-2"
            $0.email = "bo@example.test"
        }
        try await harness.signIn()
        #expect(account.allowsWebSearch("gpt-6-luna"), "A different account gets search again")

        account.webSearchRefused("gpt-6-luna")
        await account.signOut()
        #expect(account.allowsWebSearch("gpt-6-luna"), "Signing out forgets the refusal too")
    }

    @Test(.spec("chatgpt-sign-in/reinstalled-app-starts-signed-out"))
    func reinstallCheck() async throws {
        let first = ChatGPTHarness()
        try await first.signIn()
        let kept = first.keychain
        let hostID = FakeOpenAI.parameters(of: try await first.begin().authorizeURL)["ext_agent_host_id"]
        first.close()

        // The app and its defaults are gone. The Keychain is not.
        let second = ChatGPTHarness(keychain: kept, openai: first.openai, session: first.session)
        defer { second.close() }

        #expect(await second.account.state == .signedOut(endedBecause: nil))
        #expect(second.preferences.chatGPTInstalled)
        let strings = kept.storedStrings
        #expect(
            !strings.contains {
                $0.hasPrefix("refresh-") || $0.hasPrefix("access-") || $0.contains("@")
                    || $0.split(separator: ".").count == 3
            }, "The refresh, access and ID tokens and the email are gone")
        #expect(FakeOpenAI.parameters(of: try await second.begin().authorizeURL)["ext_agent_host_id"] == hostID)
        for _ in 0..<200 where first.openai.revokedTokens.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(first.openai.revokedTokens == ["refresh-1"], "The old session is revoked too")
    }

    @Test(.spec("chatgpt-sign-in/free-account-signs-in"))
    func freeAccountSignsIn() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        harness.openai.configure { $0.planType = "free" }

        try await harness.signIn()

        #expect(await harness.account.state == .signedIn(email: "ana@example.test"))
        #expect(!holdsNoSession(harness.keychain), "The session is kept")
        #expect(harness.preferences.chatGPTEndReason == nil, "Nothing says the plan is a problem")
        #expect(await harness.account.availableModels().isEmpty == false)
    }

    @Test(.spec("chatgpt-sign-in/session-survives-a-relaunch"))
    func sessionSurvivesARelaunch() async throws {
        let first = ChatGPTHarness()
        try await first.signIn()
        await first.account.acceptWelcome()

        // The app quits and opens again: a new account over the same Keychain and preferences.
        let second = ChatGPTHarness(
            keychain: first.keychain, suite: first.suite, clock: first.clock, openai: first.openai,
            session: first.session)
        defer { first.close() }

        #expect(await second.account.state == .signedIn(email: "ana@example.test"))
        let token = try await second.account.accessToken()
        #expect(token == "access-1", "The next turn can use the stored token without signing in again")
        #expect(first.openai.exchangeCount == 1)
    }
}
