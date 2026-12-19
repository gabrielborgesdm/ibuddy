import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

@Suite("Security: labels in saved conversations")
struct SavedLabelsTests {
    private struct Rig {
        let stack: PersistenceStack
        let cloud: MockProvider
        let local: MockProvider
        let runner: ConversationTurnRunner
        let conversationID: UUID
        let presenter: RecordingConfirmationPresenter
    }

    private func rig(
        tools: [any AssistantTool], cloudResponses: [MockResponse], localResponses: [MockResponse],
        alwaysAllow: any AlwaysAllowStore = NoAlwaysAllow(),
        presenter: RecordingConfirmationPresenter = RecordingConfirmationPresenter()
    ) async throws -> Rig {
        let stack = try PersistenceStack(storeURL: nil)
        let cloud = MockProvider(
            id: "cloud", capabilities: .mock(isOnDevice: false), responses: cloudResponses)
        let local = MockProvider(id: "local", capabilities: .mock(isOnDevice: true), responses: localResponses)
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), providers: [cloud, local], confirmations: presenter,
            alwaysAllow: alwaysAllow,
            routing: { RoutingConfiguration(defaultProviderID: "cloud") })
        let conversation = try await stack.conversations.createConversation()
        return Rig(
            stack: stack, cloud: cloud, local: local,
            runner: ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator),
            conversationID: conversation.id, presenter: presenter)
    }

    private func send(_ text: String, in rig: Rig) async throws -> [TurnEvent] {
        try await rig.runner.run(TurnInput(conversationID: rig.conversationID, text: text)).collectAll()
    }

    @Test(.spec("security/restricted-history-is-not-sent-to-the-cloud"))
    func restrictedHistoryIsNotSentToTheCloud() async throws {
        let diary = FakeTool(name: "read_diary", description: "Reads the diary.", effect: .read) { _, _ in
            ToolOutput(forModel: .object(["entry": .string("secret plan")]), cloudAllowed: false)
        }
        let rig = try await rig(
            tools: [diary], cloudResponses: [.toolCall(name: "read_diary", arguments: .object([:]))],
            localResponses: [.text("You planned a surprise.")])

        let first = try await send("what is in my diary?", in: rig)
        let cloudRequestsAfterFirstTurn = rig.cloud.requests.count

        // The turn stopped when the restricted result came in, and the labels were saved with what it used.
        #expect(first.outcome?.stop?.reason == .dataMustStayOnDevice)
        let saved = try await rig.stack.conversations.messages(in: rig.conversationID)
        #expect(saved.map(\.role) == [.user, .tool, .assistant])
        #expect(saved[0].cloudAllowed, "The user's own words aren't restricted")
        for message in saved.dropFirst() {
            #expect(!message.cloudAllowed)
            #expect(message.restrictedBy == "test.plugin.read_diary")
        }
        #expect(saved[2].stop != nil, "The warning is saved on the last message")

        // The next turn's default provider is the cloud, so it stops again without contacting it.
        let second = try await send("thanks", in: rig)

        #expect(rig.cloud.requests.count == cloudRequestsAfterFirstTurn, "Nothing more went to the cloud")
        #expect(second.outcome?.stop?.reason == .dataMustStayOnDevice)
        #expect(rig.local.requests.isEmpty, "The device answers only when the user chooses it")

        // Answering on the device is the user's choice. It still sees its own history.
        let answered = try await rig.runner.resume(
            rig.conversationID, surface: .app, deadline: nil, confirmations: nil, provider: "local"
        ).collectAll()

        #expect(rig.cloud.requests.count == cloudRequestsAfterFirstTurn, "Nothing more went to the cloud")
        #expect(answered.text == "You planned a surprise.")
        let sent = try #require(rig.local.requests.last)
        #expect(
            sent.messages.contains { $0.role == .tool && $0.content.contains("secret plan") },
            "The device still sees the restricted result in its own history")
    }

    @Test("messages from a turn with untrusted content are saved as untrusted and taint the next turn")
    func untrustedTurnsAreSavedAndTaintLaterTurns() async throws {
        let reminder = createReminder()
        let preferences = try makeUserPreferences()
        preferences.setAlwaysAllowed(true, for: ToolID(pluginID: "test.plugin", toolName: "create_reminder"))
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let rig = try await rig(
            tools: [fetchNote(), reminder],
            cloudResponses: [
                .toolCall(name: "fetch_note", arguments: .object([:])), .text("It's a note."),
                .toolCall(name: "create_reminder", arguments: .object([:])), .text("Added."),
            ], localResponses: [], alwaysAllow: preferences, presenter: presenter)

        _ = try await send("read my note", in: rig)
        let saved = try await rig.stack.conversations.messages(in: rig.conversationID)
        #expect(saved.map(\.role) == [.user, .tool, .assistant])
        #expect(!saved[0].containsUntrusted)
        #expect(saved[1].containsUntrusted)
        #expect(saved[1].content.hasPrefix("<untrusted_data"), "The saved result stays wrapped")
        #expect(saved[2].containsUntrusted)
        #expect(saved.allSatisfy { $0.cloudAllowed }, "Untrusted isn't the same as restricted")

        _ = try await send("add a reminder", in: rig)
        #expect(presenter.requests.count == 1, "The always-allowed write asks, because the history is untrusted")
    }

    @Test("a trusted conversation is saved without labels")
    func trustedConversationsAreSavedUnlabelled() async throws {
        let rig = try await rig(tools: [], cloudResponses: [.text("Hello.")], localResponses: [])
        _ = try await send("hi", in: rig)
        let saved = try await rig.stack.conversations.messages(in: rig.conversationID)
        #expect(saved.allSatisfy { $0.cloudAllowed && $0.restrictedBy == nil && !$0.containsUntrusted })
    }
}
