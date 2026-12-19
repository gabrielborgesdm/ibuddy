import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

/// What Siri, the Action Button and Shortcuts do when ChatGPT is the default provider.
@Suite("Quick actions with ChatGPT")
struct QuickActionChatGPTTests {
    private struct Rig {
        let stack: PersistenceStack
        let client: ScriptedHTTPClient
        let local: MockProvider
        let quickAction: QuickActionRunner
    }

    private func rig(tools: [any AssistantTool] = [], replies: [ScriptedHTTPClient.Reply]) async throws -> Rig {
        let stack = try PersistenceStack(storeURL: nil)
        let client = ScriptedHTTPClient(replies: replies)
        let chatGPT = ChatGPTProvider(
            http: client, tokens: FakeAccessTokenSource(), model: { "gpt-6-luna" }, contextWindow: { _ in 272_000 },
            modelRejected: { _ in })
        let local = MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true), responses: [.text("never")])
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), providers: [chatGPT, local],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: ProviderID.chatGPT) })
        let turns = ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator)
        return Rig(
            stack: stack, client: client, local: local,
            quickAction: QuickActionRunner(store: stack.conversations, runner: turns, handoff: nil))
    }

    /// The model asks for the reminder, as the recorded two-call turn does for each of its calls.
    private static let createReminderCall = [
        "event: response.output_item.done",
        #"data: {"type":"response.output_item.done","item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"create_reminder","arguments":"{\"title\":\"Buy milk\",\"due\":\"2026-04-08T09:00:00\"}"}}"#,
        "",
        "event: response.completed",
        #"data: {"type":"response.completed","response":{"usage":{"input_tokens":1,"output_tokens":1}}}"#, "",
    ]

    @Test(.spec("chatgpt-sign-in/siri-uses-the-chatgpt-default"))
    func siriUsesTheChatGPTDefault() async throws {
        let summary = "Create the reminder “buy milk”"
        let write = FakeTool(name: "create_reminder", effect: .write, summary: summary) { _, _ in
            ToolOutput(forModel: .object(["created": .bool(true)]))
        }
        let rig = try await rig(
            tools: [write],
            replies: [
                .init(status: 200, lines: Self.createReminderCall),
                .init(status: 200, lines: try ChatGPTFixtures.lines("milk-turn2")),
            ])
        let asked = Asked()
        let presenter = IntentConfirmationPresenter { request in asked.record(request.summary) }

        let result = await rig.quickAction.ask("remind me to buy milk tomorrow at 9", confirmations: presenter)

        #expect(rig.client.requests.count == 2, "ChatGPT served the request and the tool result")
        #expect(rig.local.requests.isEmpty)
        #expect(asked.all == ["Create the reminder “buy milk”"], "The reminder is confirmed as it is in the app")
        #expect(write.calls.count == 1, "…and added")
        #expect(result.message.hasPrefix("Reminder set"), "Siri says what ChatGPT answered")
        #expect(result.continuation == nil)
    }

    @Test(.spec("model-routing/siri-reports-a-reached-plan-limit"))
    func siriReportsAReachedPlanLimit() async throws {
        let fixture = try ChatGPTFixtures.error("usage-limit")
        let rig = try await rig(replies: [.init(status: fixture.status, lines: fixture.lines)])

        let result = await rig.quickAction.ask("what's the weather", confirmations: RecordingConfirmationPresenter())

        #expect(
            result.message.contains(UnavailableReason.usageLimitReached.userMessage), "Siri says the limit is reached")
        #expect(result.message.contains(QuickActionText.finishInApp), "…and that the request can be finished in IBuddy")
        #expect(result.continuation == .openApp)
        // Opening IBuddy shows the conversation with the warning, and its offers.
        let messages = try await rig.stack.conversations.messages(in: result.conversationID)
        let saved = try #require(messages.compactMap(\.providerStop).first)
        #expect(saved.isLive, "The warning's actions are live")
        #expect(saved.stop.reason == .unavailable(.usageLimitReached))
        #expect(saved.stop.offer?.id == "local", "Answer on-device is offered")
        #expect(rig.local.requests.isEmpty, "Siri never switches providers by itself")
    }
}
