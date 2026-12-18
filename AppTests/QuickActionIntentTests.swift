import AppIntents
import Foundation
import IBuddyAgent
import IBuddyTestSupport
import Testing

@testable import IBuddy

/// The intents are thin: they hand the prompt to the shared quick-action runner.
///
/// The scenarios themselves are
/// covered by `QuickActionTests` and `HandoffTests` in the agent package, which run on a Mac.
@Suite("Quick action intents")
struct QuickActionIntentTests {
    @MainActor
    private func environment() throws -> AppEnvironment {
        var configuration = AppEnvironment.Configuration()
        configuration.inMemory = true
        configuration.usesMockProvider = true
        return try AppEnvironment(configuration)
    }

    @Test("Ask IBuddy returns the answer and saves the exchange in General")
    @MainActor
    func askReturnsTheAnswer() async throws {
        let environment = try environment()
        let intent = AskIBuddyIntent(prompt: "hello", environment: environment)

        let result = try await intent.perform()

        let answer = try #require(result.value)
        #expect(!answer.isEmpty)
        let saved = try await environment.stack.conversations.conversations()
        #expect(saved.count == 1)
        let messages = try await environment.stack.conversations.messages(in: try #require(saved.first).id)
        #expect(messages.first?.content == "hello")
    }

    @Test(.spec("quick-actions/ask-while-the-device-is-locked"))
    func askNeedsAnUnlockedDevice() {
        #expect(AskIBuddyIntent.authenticationPolicy == .requiresAuthentication)
    }

    @Test("the Quick Ask control opens the link the app understands")
    func quickAskLinkMatchesTheAppsLink() {
        #expect(OpenQuickAskIntent.link == DeepLink.quickAsk.url)
        #expect(DeepLink(url: OpenQuickAskIntent.link) == .quickAsk)
    }

    @Test("the app router follows deep links")
    @MainActor
    func routerFollowsLinks() throws {
        let router = AppRouter()
        let id = UUID()

        router.open(url: try #require(URL(string: "ibuddy://conversation/\(id.uuidString)?access=reminders")))
        #expect(router.path == [.existing(id)])
        #expect(router.takePendingAccess(for: id) == nil, "A link from outside can't ask for a permission prompt")

        router.open(url: DeepLink.quickAsk.url)
        let opened = router.path
        #expect(opened.count == 1 && opened != [.existing(id)], "The Quick Ask link opens a new conversation")

        router.open(url: try #require(URL(string: "https://example.com")))
        #expect(router.path == opened, "Links that aren't ours are ignored")
    }
}
