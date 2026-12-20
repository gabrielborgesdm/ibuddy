import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// What Siri and Shortcuts get from "Ask IBuddy" when ChatGPT searches the web.
@Suite("Quick actions with web search")
struct QuickActionWebSearchTests {
    private struct Rig {
        let client: ScriptedHTTPClient
        let local: MockProvider
        let quickAction: QuickActionRunner
    }

    private func rig(
        tools: [any AssistantTool] = [], replies: [ScriptedHTTPClient.Reply],
        alwaysAllow: any AlwaysAllowStore = NoAlwaysAllow()
    ) async throws -> Rig {
        let stack = try PersistenceStack(storeURL: nil)
        let client = ScriptedHTTPClient(replies: replies)
        let chatGPT = ChatGPTProvider(
            http: client, tokens: FakeAccessTokenSource(), model: { "gpt-6-luna" }, contextWindow: { _ in 272_000 })
        let local = MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true), responses: [.text("never")])
        let orchestrator = Orchestrator(
            catalog: makeCatalog(tools), providers: [chatGPT, local],
            confirmations: RecordingConfirmationPresenter(), alwaysAllow: alwaysAllow,
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: ProviderID.chatGPT) },
            router: OfferEverythingRouter())
        let turns = ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator)
        return Rig(
            client: client, local: local,
            quickAction: QuickActionRunner(store: stack.conversations, runner: turns, handoff: nil))
    }

    private func cited() throws -> ScriptedHTTPClient.Reply {
        .init(status: 200, lines: try ChatGPTFixtures.lines("web-search-cited"))
    }

    @Test(.spec("quick-actions/siri-answer-after-a-search"))
    func siriAnswerAfterASearch() async throws {
        let rig = try await rig(replies: [try cited()])

        let result = await rig.quickAction.ask(
            "what's the latest iOS version", confirmations: RecordingConfirmationPresenter())
        let spoken = result.spokenMessage

        #expect(spoken == "The latest released version is **iOS 27.3**.", "What Siri says")
        for marker in ["http", "apple.com/", "](", "([", "utm_source"] {
            #expect(!spoken.contains(marker), "Siri doesn't read “\(marker)” aloud")
        }
    }

    @Test(.spec("quick-actions/shortcut-output-keeps-the-links"))
    func shortcutOutputKeepsTheLinks() async throws {
        let rig = try await rig(replies: [try cited()])

        let result = await rig.quickAction.ask(
            "what's the latest iOS version", confirmations: RecordingConfirmationPresenter())

        #expect(
            result.message
                == "The latest released version is **iOS 27.3**. ([apple.com](https://www.apple.com/newsroom/2026/12/apple-expands-siri-ai-to-be-even-more-helpful-with-27-3-software-updates/?utm_source=openai))",
            "The shortcut receives the answer as written, citation link included")
    }

    @Test(.spec("quick-actions/search-from-siri-forces-confirmation"))
    func searchFromSiriForcesConfirmation() async throws {
        let preferences = try makeUserPreferences()
        preferences.setAlwaysAllowed(true, for: ToolID(pluginID: "test.plugin", toolName: "reminders_add"))
        let add = FakeTool(name: "reminders_add", effect: .write, summary: "Add “Watch the eclipse”") { _, _ in
            ToolOutput(forModel: .object(["created": .bool(true)]))
        }
        let rig = try await rig(
            tools: [add],
            replies: [
                .init(status: 200, lines: try ChatGPTFixtures.lines("web-search-then-call")),
                .init(status: 200, lines: try ChatGPTFixtures.lines("web-search-not-used")),
            ],
            alwaysAllow: preferences)
        let asked = Mutex<[ConfirmationRequest]>([])
        let siri = IntentConfirmationPresenter { request in asked.withLock { $0.append(request) } }

        _ = await rig.quickAction.ask("remind me to watch the next eclipse", confirmations: siri)

        let requests = asked.withLock { $0 }
        #expect(requests.map(\.reason) == [.untrustedContent], "Siri asks anyway")
        let question = try #require(requests.first?.spokenQuestion)
        #expect(question.hasPrefix("Add “Watch the eclipse”"), "Siri says what it will do")
        #expect(
            question.contains("Asking because this conversation used content that someone else may have written"),
            "…and why it asks")
        #expect(add.calls.count == 1, "…then adds it once confirmed")
    }

    @Test(.spec("quick-actions/siri-asks-while-offline"))
    func siriAsksWhileOffline() async throws {
        let rig = try await rig(replies: [.init(failure: URLError(.notConnectedToInternet))])

        let result = await rig.quickAction.ask(
            "what's the latest iOS version", confirmations: RecordingConfirmationPresenter())

        #expect(result.message.contains(StopMessage.network("ChatGPT")), "\(result.message)")
        #expect(rig.client.requests.count == 1, "The one attempt failed to connect, and nothing was sent again")
        #expect(rig.local.requests.isEmpty, "No other provider answers, so no search runs anywhere")
    }
}
