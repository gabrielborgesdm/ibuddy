import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("ChatGPT sign-out and models")
struct ChatGPTSessionTests {
    private func holdsNoTokens(_ keychain: InMemoryKeychain) -> Bool {
        !keychain.storedStrings.contains { $0.hasPrefix("refresh-") || $0.contains("access-") || $0.contains("@") }
    }

    @Test(.spec("security/nothing-stored-after-sign-out"), .spec("chatgpt-sign-in/sign-out"))
    func nothingStoredAfterSignOut() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        harness.preferences.defaultProviderID = .chatGPT
        let other = ProviderID("apple.foundation-model")

        await harness.account.signOut()

        #expect(holdsNoTokens(harness.keychain), "No token and no account email remain")
        #expect(harness.openai.revokedTokens == ["refresh-1"], "The refresh token was revoked at OpenAI")
        #expect(await harness.account.state == .signedOut(endedBecause: nil))
        #expect(harness.preferences.defaultProviderID == nil, "The default goes back to Automatic")
        #expect(
            harness.keychain.storedStrings.contains("client-issued-1")
                && harness.keychain.storedStrings.contains("user-1"),
            "The registration and the account id aren't credentials, so they stay")
        harness.preferences.defaultProviderID = other
        await harness.account.signOut()
        #expect(harness.preferences.defaultProviderID == other, "Another provider stays the default")
    }

    @Test(.spec("chatgpt-sign-in/sign-out-while-offline"))
    func signOutWhileOffline() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        harness.openai.configure { $0.offline = true }

        await harness.account.signOut()

        #expect(holdsNoTokens(harness.keychain), "The session is deleted from the device")
        #expect(await harness.account.state == .signedOut(endedBecause: nil))
        #expect(harness.openai.revokedTokens.isEmpty, "The revocation couldn't be sent")
    }

    @Test(.spec("chatgpt-sign-in/model-list-can-t-be-read-after-sign-in"))
    func modelListCannotBeReadAfterSignIn() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        harness.openai.configure { $0.modelsStatus = 503 }

        try await harness.signIn()

        #expect(await harness.account.state.isSignedIn, "The session is kept")
        #expect(harness.preferences.chatGPTModel == nil, "No model is chosen")
        #expect(await harness.account.missingSessionReason() == nil)

        harness.openai.configure { $0.modelsStatus = 200 }
        await harness.account.refreshModels()
        #expect(harness.preferences.chatGPTModel == "gpt-6-luna", "The next read chooses the default")
    }

    @Test(.spec("chatgpt-sign-in/nothing-is-sent-before-the-welcome-is-accepted"))
    func noModelForTurnsBeforeTheWelcomeIsAccepted() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        #expect(harness.preferences.chatGPTModel == "gpt-6-luna", "A model was chosen at sign-in")

        #expect(harness.account.modelForTurns == nil, "Turns get no model while the welcome sheet is open")

        harness.preferences.chatGPTWelcomeShown = true
        #expect(harness.account.modelForTurns == "gpt-6-luna", "Continue on the welcome sheet hands turns the model")
    }

    @Test(.spec("chatgpt-sign-in/model-list-can-t-be-read-after-sign-in"))
    func launchReadsTheModelListAgain() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        harness.openai.configure { $0.modelsStatus = 503 }
        try await harness.signIn()
        #expect(harness.preferences.chatGPTModel == nil)

        harness.openai.configure { $0.modelsStatus = 200 }
        await harness.account.prepareForLaunch()

        #expect(
            harness.preferences.chatGPTModel == "gpt-6-luna", "The next launch reads the list and chooses the default")
    }

    @Test(.spec("security/plugins-can-t-read-chatgpt-tokens"))
    func pluginsCannotReadChatGPTTokens() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()

        for namespace in ["chatgpt", "ibuddy.chatgpt", "app-secrets.chatgpt", "openai.chatgpt"] {
            let plugin = KeychainSecretStore(keychain: harness.keychain, namespace: namespace)
            for key in ["refresh_token", "access_token", "id_token", "email", "client_id"] {
                #expect(try await plugin.secret(forKey: key) == nil, "\(namespace) read \(key)")
            }
        }
    }

    @Test("a plan that isn't eligible ends the session, from the first read or any later one")
    func notEligible() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        harness.openai.configure {
            $0.modelsStatus = 403
            $0.modelsError = "subscription_sharing_user_not_eligible"
        }

        try await harness.signIn()

        #expect(holdsNoTokens(harness.keychain))
        #expect(await harness.account.state == .signedOut(endedBecause: .planNotEligible))
        #expect(await harness.account.missingSessionReason() == .planNotEligible)

        let later = ChatGPTHarness()
        defer { later.close() }
        try await later.signIn()
        later.openai.configure {
            $0.modelsStatus = 403
            $0.modelsError = "subscription_sharing_user_not_eligible"
        }
        await later.account.refreshModels()
        #expect(await later.account.state == .signedOut(endedBecause: .planNotEligible))
    }

    @Test(.spec("chatgpt-sign-in/chosen-model-is-no-longer-offered"))
    func modelNoLongerOffered() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        await harness.account.chooseModel("gpt-5.6-luna")
        harness.openai.configure { $0.models = [.init("gpt-6-luna", "GPT-6 Luna", 272_000)] }

        await harness.account.refreshModels()

        #expect(harness.preferences.chatGPTModel == "gpt-6-luna")
        #expect(await harness.account.removedModelName() == "gpt-5.6-luna")
        await harness.account.chooseModel("gpt-6-luna")
        #expect(await harness.account.removedModelName() == nil, "Choosing a model acknowledges the note")
    }

    @Test("a rejected model is replaced even if it is still listed")
    func rejectedModel() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        #expect(harness.preferences.chatGPTModel == "gpt-6-luna")

        await harness.account.refreshModels(rejecting: "gpt-6-luna")

        #expect(harness.preferences.chatGPTModel == "gpt-5.6-luna", "The default excludes the rejected model")
    }

    @Test("a rejected token is renewed once while the list is read")
    func modelListRenewsOnce() async throws {
        let harness = ChatGPTHarness()
        defer { harness.close() }
        try await harness.signIn()
        harness.openai.configure {
            $0.rejectedAccessTokens = ["access-1"]
            $0.models = [.init("gpt-6-luna", "GPT-6 Luna", 1)]
        }
        await harness.account.chooseModel("old-model")

        await harness.account.refreshModels()

        #expect(harness.openai.refreshCount == 1)
        #expect(harness.preferences.chatGPTModel == "gpt-6-luna")
        #expect(await harness.account.state.isSignedIn)

        harness.openai.configure { $0.rejectedAccessTokens = ["access-2", "access-3"] }
        await harness.account.refreshModels()
        #expect(
            await harness.account.state == .signedOut(endedBecause: .signedOut), "A second rejection ends the session")
    }

    @Test("the default model is the newest gpt- family, then the first listed")
    func defaultModelChoice() {
        let list = [
            RemoteModel(id: "o-mini", displayName: "O"), RemoteModel(id: "gpt-5.6-luna", displayName: "A"),
            RemoteModel(id: "gpt-6-luna", displayName: "B"), RemoteModel(id: "gpt-5.10-luna", displayName: "C"),
        ]
        #expect(ChatGPTAccount.defaultModel(in: list).id == "gpt-6-luna")
        #expect(ChatGPTAccount.defaultModel(in: [list[0]]).id == "o-mini")
    }
}
