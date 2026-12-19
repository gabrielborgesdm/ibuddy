import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyUI

/// Records what the model opened and whether its sheet was dismissed.
@MainActor
final class SheetLog {
    private(set) var opened: [URL] = []
    private(set) var dismissed = false

    /// A sheet the user leaves open until it is dismissed.
    var staysOpen: @MainActor @Sendable (URL) async -> Void {
        { [self] url in
            opened.append(url)
            do { try await Task.sleep(for: .seconds(60)) } catch { dismissed = true }
        }
    }

    /// A sheet the user closes at once.
    var closesAtOnce: @MainActor @Sendable (URL) async -> Void {
        { [self] url in opened.append(url) }
    }
}

/// The addresses the model asked to open.
@MainActor
final class URLLog {
    var urls: [URL] = []
}

@Suite("ChatGPTSettingsModel")
@MainActor
struct ChatGPTSettingsModelTests {
    private func model(_ account: PreviewChatGPTAccount, opened: URLLog = URLLog()) -> ChatGPTSettingsModel {
        ChatGPTSettingsModel(account: account, openURL: { url in opened.urls.append(url) })
    }

    @Test(.spec("chatgpt-sign-in/first-sign-in-succeeds"))
    func signInFinishes() async {
        let account = PreviewChatGPTAccount()
        let model = model(account)
        let sheet = SheetLog()

        let signedIn = await model.signIn(using: sheet.staysOpen)

        #expect(signedIn)
        #expect(model.isSignedIn, "ChatGPT is available once the account is signed in")
        #expect(model.email == "person@example.com")
        #expect(model.notice == nil)
        #expect(model.showsWelcome, "Nothing is sent to OpenAI before the user has seen the disclosure")
        #expect(await eventually { sheet.dismissed }, "The sheet closes by itself once the callback is in")
        #expect(await account.cancelCount == 0)
    }

    @Test(.spec("chatgpt-sign-in/user-cancels-the-sign-in"))
    func closingTheSheet() async {
        let account = PreviewChatGPTAccount(callback: nil)
        let model = model(account)
        let sheet = SheetLog()

        let signedIn = await model.signIn(using: sheet.closesAtOnce)

        #expect(!signedIn)
        #expect(model.notice == nil)
        #expect(!model.isSignedIn)
        #expect(await account.cancelCount == 1, "The attempt ends")
        #expect(!model.isSigningIn)
    }

    @Test(
        "each way a sign-in can end shows its own message",
        arguments: [
            (ChatGPTSignInError.declined, ChatGPTNotice.declined),
            (.offline, .offline),
            (.planUsageNotGranted, .planUsageNotGranted),
            (.rejected, .failed),
        ])
    func signInEnds(error: ChatGPTSignInError, notice: ChatGPTNotice) async {
        let account = PreviewChatGPTAccount(outcome: .fails(error))
        let model = model(account)

        let signedIn = await model.signIn(using: SheetLog().staysOpen)

        #expect(!signedIn)
        #expect(model.notice == notice)
        #expect(!model.isSignedIn)
    }

    @Test(.spec("chatgpt-sign-in/user-declines-on-openai-s-page"))
    func userDeclines() async {
        let model = model(PreviewChatGPTAccount(outcome: .fails(.declined)))

        let signedIn = await model.signIn(using: SheetLog().staysOpen)

        #expect(!signedIn)
        #expect(!model.isSignedIn, "Settings stays signed out")
        #expect(model.notice == .declined, "It says IBuddy wasn't given access")
        #expect(model.email == nil)
    }

    @Test(.spec("chatgpt-sign-in/plan-usage-not-granted"))
    func planUsageNotGranted() async {
        let model = model(PreviewChatGPTAccount(outcome: .fails(.planUsageNotGranted)))

        let signedIn = await model.signIn(using: SheetLog().staysOpen)

        #expect(!signedIn)
        #expect(!model.isSignedIn)
        #expect(model.notice == .planUsageNotGranted, "Settings shows the permission message")
    }

    @Test(.spec("chatgpt-sign-in/signing-in-with-a-different-account"))
    func signingInWithADifferentAccount() async {
        // The account the user signed out of is gone, and this one starts without the welcome flag.
        let account = PreviewChatGPTAccount(
            state: .signedOut(endedBecause: nil), welcome: false, outcome: .signsIn(email: "bo@example.com"))
        let model = model(account)

        let signedIn = await model.signIn(using: SheetLog().staysOpen)

        #expect(signedIn)
        #expect(model.email == "bo@example.com", "Settings shows the new account")
        #expect(model.showsWelcome, "The welcome sheet is shown again")
    }

    @Test(.spec("chatgpt-sign-in/sign-in-while-offline"))
    func signInCannotStart() async {
        let failing = PreviewChatGPTAccount()
        await failing.setBeginError(.offline)
        let model = model(failing)

        #expect(await model.signIn(using: SheetLog().staysOpen) == false)
        #expect(model.notice == .offline, "Settings says ChatGPT couldn't be reached")
        #expect(!model.isSignedIn)
    }

    @Test("signing in with a plan that ends at once shows it isn't eligible")
    func notEligibleAfterSignIn() async {
        let account = PreviewChatGPTAccount()
        await account.set(endsSessionOnRefresh: .planNotEligible)
        let model = model(account)

        let signedIn = await model.signIn(using: SheetLog().staysOpen)

        #expect(!signedIn)
        #expect(model.notice == .notEligible)
    }

    @Test(.spec("chatgpt-sign-in/welcome-sheet-after-the-first-sign-in"))
    func welcomeComesBack() async {
        let account = PreviewChatGPTAccount(state: .signedIn(email: "a@b.c"), chosen: "gpt-6-luna")
        let model = model(account)

        await model.load()
        #expect(model.showsWelcome)
        let points = ChatGPTWelcomeSheet.points.map(\.text)
        #expect(points.contains { $0.contains("count against your ChatGPT plan") })
        #expect(points.contains { $0.contains("sent to OpenAI") && $0.contains("tools find") })
        #expect(
            points.contains { $0.contains("search the web") && $0.contains("OpenAI runs these searches") },
            "The sheet says ChatGPT can search the web, and who runs the searches")

        model.showsWelcome = false  // closed without Continue
        await model.load()
        #expect(model.showsWelcome, "It is shown again")

        await model.continueFromWelcome()
        #expect(!model.showsWelcome)
        #expect(await account.welcome)
        await model.load()
        #expect(!model.showsWelcome, "Never again after Continue")
    }

    @Test(.spec("chatgpt-sign-in/settings-mention-web-search"))
    func settingsMentionWebSearch() async {
        let account = PreviewChatGPTAccount(state: .signedIn(email: "a@b.c"), chosen: "gpt-6-luna", welcome: true)
        let model = model(account)

        await model.load()

        #expect(
            model.footerLines.contains { $0.contains("search the web") && $0.contains("OpenAI runs these searches") },
            "Signed in, the section says ChatGPT can search the web and OpenAI runs the searches")
    }

    @Test("loading reads the model list, and the chosen model is kept")
    func loadReadsModels() async {
        let account = PreviewChatGPTAccount(state: .signedIn(email: "a@b.c"), chosen: "gpt-5.6-luna", welcome: true)
        let model = model(account)

        await model.load()

        #expect(model.models.map(\.id) == ["gpt-6-luna", "gpt-5.6-luna"])
        #expect(model.chosenModelID == "gpt-5.6-luna")
        #expect(await account.refreshes.count == 1, "The list is read again when Settings opens")
    }

    @Test("Settings shows the note for a model no longer offered, and choosing clears it")
    func chosenModelGone() async {
        let account = PreviewChatGPTAccount(state: .signedIn(email: "a@b.c"), chosen: "gone-model", welcome: true)
        let model = model(account)

        await model.load()

        #expect(model.removedModelName == "gone-model")
        #expect(model.chosenModelID == "gpt-6-luna")

        await model.chooseModel("gpt-5.6-luna")
        #expect(model.chosenModelID == "gpt-5.6-luna")
        #expect(model.removedModelName == nil, "Choosing acknowledges the note")
        #expect(await account.chosen == "gpt-5.6-luna")
    }

    @Test("a session that ends shows the reason")
    func sessionEnds() async {
        let account = PreviewChatGPTAccount(state: .signedIn(email: "a@b.c"), welcome: true)
        let model = model(account)
        let watching = Task { await model.observe() }
        #expect(await eventually { model.isSignedIn })

        await account.set(state: .signedOut(endedBecause: .signedOut))

        #expect(await eventually { model.notice == .signedOutAfterExpiry })
        #expect(!model.isSignedIn)
        watching.cancel()
    }

    @Test(.spec("chatgpt-sign-in/plan-ends-after-sign-in"))
    func planEndsWhileWatching() async {
        let account = PreviewChatGPTAccount(state: .signedIn(email: "a@b.c"), welcome: true)
        let model = model(account)
        let watching = Task { await model.observe() }
        #expect(await eventually { model.isSignedIn })

        await account.set(state: .signedOut(endedBecause: .planNotEligible))

        #expect(await eventually { model.notice == .notEligible }, "Settings says the plan doesn't include it")
        #expect(!model.isSignedIn)
        watching.cancel()
    }

    @Test(.spec("chatgpt-sign-in/manage-usage-opens-chatgpt-settings"))
    func manageUsage() async {
        let opened = URLLog()
        let model = model(PreviewChatGPTAccount(state: .signedIn(email: "a@b.c")), opened: opened)

        await model.manageUsage()

        #expect(opened.urls == [URL(string: "https://chatgpt.com/settings/usage")!])
    }

    @Test(.spec("chatgpt-sign-in/sign-out"))
    func signOut() async {
        let account = PreviewChatGPTAccount(state: .signedIn(email: "a@b.c"), welcome: true)
        let model = model(account)
        await model.load()

        model.confirmsSignOut = true
        await model.signOut()

        #expect(!model.confirmsSignOut)
        #expect(!model.isSignedIn)
        #expect(model.models.isEmpty)
        #expect(await account.signOutCount == 1)
    }
}

@Suite("ProvidersSettingsModel with ChatGPT")
@MainActor
struct ChatGPTProviderChoiceTests {
    private func model(
        chatGPT reason: UnavailableReason?, defaultID: ProviderID?
    ) async throws -> ProvidersSettingsModel {
        let suite = "ibuddy-ui-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let preferences = UserPreferences(defaults: defaults)
        preferences.defaultProviderID = defaultID
        let model = ProvidersSettingsModel(
            statuses: {
                [
                    ProviderStatus(
                        id: "apple", displayName: "Apple Intelligence", isOnDevice: true, availability: .available),
                    ProviderStatus(
                        id: .chatGPT, displayName: "ChatGPT", isOnDevice: false,
                        availability: reason.map { .unavailable($0) } ?? .available),
                ]
            }, preferences: preferences)
        await model.refresh()
        return model
    }

    @Test("ChatGPT is a choice while signed in", .spec("chatgpt-sign-in/first-sign-in-succeeds"))
    func listedWhileSignedIn() async throws {
        let model = try await model(chatGPT: nil, defaultID: nil)
        #expect(model.defaultChoices.map(\.name) == ["Apple Intelligence", "ChatGPT"])
        let waiting = try await self.model(chatGPT: .missingConfiguration, defaultID: nil)
        #expect(
            waiting.defaultChoices.map(\.name) == ["Apple Intelligence", "ChatGPT"], "Signed in, before the welcome")
    }

    @Test(.spec("chatgpt-sign-in/signed-out-chatgpt-can-t-be-made-the-default"))
    func hiddenWhileSignedOut() async throws {
        let model = try await model(chatGPT: .signedOut, defaultID: nil)
        #expect(model.defaultChoices.map(\.name) == ["Apple Intelligence"])
    }

    @Test("ChatGPT stays listed, marked signed out, while it is the default")
    func staysListedWhileDefault() async throws {
        let model = try await model(chatGPT: .signedOut, defaultID: .chatGPT)
        #expect(model.defaultChoices.map(\.id) == ["apple", .chatGPT])
        #expect(model.defaultChoices.last?.note == "Signed out")
    }

    @Test("the routing modes are listed with the preferred model first")
    func routingModesOrder() {
        #expect(RoutingMode.allCases.first == .userDefault)
    }
}
