import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

@Suite("ConversationTurnRunner")
struct ConversationTurnRunnerTests {  // swiftlint:disable:this type_body_length
    private struct Rig {
        let stack: PersistenceStack
        let provider: MockProvider
        let runner: ConversationTurnRunner
        let conversationID: UUID
        let clock: FakeClock
        var store: ConversationStore { stack.conversations }
    }

    private func rig(
        tools: [any AssistantTool] = [], responses: [MockResponse],
        presenter: any ConfirmationPresenter = RecordingConfirmationPresenter()
    ) async throws -> Rig {
        let stack = try PersistenceStack(storeURL: nil)
        let provider = MockProvider(responses: responses)
        let clock = FakeClock()
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), provider: provider, confirmations: presenter, clock: clock)
        let conversation = try await stack.conversations.createConversation()
        return Rig(
            stack: stack, provider: provider,
            runner: ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator),
            conversationID: conversation.id, clock: clock)
    }

    private func send(_ text: String, in rig: Rig, deadline: Duration? = nil) async throws -> [TurnEvent] {
        try await rig.runner.run(TurnInput(conversationID: rig.conversationID, text: text, deadline: deadline))
            .collectAll()
    }

    // MARK: Recording

    @Test(.spec("agent/turn-is-saved-to-its-conversation"))
    func turnIsSavedToItsConversation() async throws {
        let card = IBuddyPluginSDK.Attachment(kind: "weather.card", title: "Lisbon", summary: "21 degrees")
        let weather = FakeTool(
            name: "get_weather", parameters: .object(properties: ["city": .string()], required: ["city"])
        ) { _, _ in ToolOutput(forModel: .object(["temperature": .number(21)]), attachments: [card]) }
        let rig = try await rig(
            tools: [weather],
            responses: [
                MockResponse.text("Checking. ").followed(
                    by: .toolCall(name: "get_weather", arguments: .object(["city": .string("Lisbon")]))),
                .text("It is ", "21 degrees."),
            ])

        let events = try await send("weather in Lisbon?", in: rig)
        #expect(events.outcome?.isCompleted == true)

        let saved = try await rig.store.messages(in: rig.conversationID)
        #expect(saved.map(\.role) == [.user, .assistant, .tool, .assistant])
        #expect(saved[0].content == "weather in Lisbon?")
        #expect(saved[0].status == .complete)
        #expect(saved[1].content == "Checking. ")
        #expect(saved[1].status == .complete)

        let tool = saved[2]
        #expect(tool.toolName == "get_weather")
        #expect(tool.toolID == "test.plugin.get_weather")
        #expect(tool.toolCallID == "call-1")
        #expect(tool.toolArguments?.contains("Lisbon") == true)
        #expect(tool.content.contains("21"))
        #expect(!tool.toolIsError)
        #expect(tool.attachments == [card], "The result card is saved")

        #expect(saved[3].content == "It is 21 degrees.")
        #expect(saved[3].status == .complete, "The final answer is marked complete")
    }

    @Test(.spec("agent/failed-turn-keeps-the-user-message"))
    func failedTurnKeepsTheUserMessage() async throws {
        let rig = try await rig(responses: [.failure(.unknown)])

        await #expect(throws: ProviderError.unknown) { try await send("hello", in: rig) }

        let saved = try await rig.store.messages(in: rig.conversationID)
        #expect(saved.map(\.role) == [.user, .assistant])
        #expect(saved[0].content == "hello", "The user message is kept")
        #expect(saved[1].status == .failed)
        #expect(saved[1].content == ProviderError.unknown.userMessage, "The failure is user-presentable")
    }

    @Test("a failure after some output keeps the partial answer and marks it failed")
    func failureAfterOutputKeepsPartial() async throws {
        let rig = try await rig(responses: [MockResponse(steps: [.text("Half an answer"), .fail(.unknown)])])

        await #expect(throws: ProviderError.unknown) { try await send("hello", in: rig) }

        let assistant = try #require(try await rig.store.messages(in: rig.conversationID).last)
        #expect(assistant.status == .failed)
        #expect(assistant.content == "Half an answer")
    }

    @Test("a stopped turn keeps the partial answer marked stopped")
    func stoppedTurnKeepsPartialAnswer() async throws {
        let rig = try await rig(responses: [.slowText(fragments: 20, every: .seconds(30))])
        let stream = rig.runner.run(TurnInput(conversationID: rig.conversationID, text: "go"))

        let reader = Task {
            for try await event in stream {
                if case .text = event { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        _ = try? await reader.value

        var saved: [StoredMessage] = []
        for _ in 0..<300 {
            saved = try await rig.store.messages(in: rig.conversationID)
            if saved.last?.status == .stopped { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(saved.last?.status == .stopped)
        #expect(saved.last?.content == "part 0 ")
    }

    // MARK: Concurrency

    @Test(.spec("agent/second-turn-in-a-busy-conversation"))
    func secondTurnInABusyConversation() async throws {
        let gate = Gate()
        let rig = try await rig(responses: [
            MockResponse(steps: [.text("First "), .until { await gate.wait() }, .text("done.")])
        ])
        let first = Task { try await send("one", in: rig) }
        let started = await eventually { (try? await rig.store.messages(in: rig.conversationID).count) ?? 0 >= 2 }
        #expect(started, "The first turn is running")

        await #expect(throws: TurnError.conversationBusy) { try await send("two", in: rig) }
        #expect(TurnError.conversationBusy.userMessage.isEmpty == false, "The refusal has a readable message")
        await gate.open()

        let events = try await first.value
        #expect(events.text == "First done.", "The running turn is not affected")
        let saved = try await rig.store.messages(in: rig.conversationID)
        #expect(saved.map(\.content) == ["one", "First done."], "The refused message was not saved")
    }

    @Test("turns in different conversations run at the same time")
    func differentConversationsRunTogether() async throws {
        let rig = try await rig(responses: [
            MockResponse(steps: [.delay(.milliseconds(200)), .text("A")]),
            MockResponse(steps: [.delay(.milliseconds(200)), .text("B")]),
        ])
        let other = try await rig.store.createConversation()

        async let first = rig.runner.run(TurnInput(conversationID: rig.conversationID, text: "a")).collectAll()
        async let second = rig.runner.run(TurnInput(conversationID: other.id, text: "b")).collectAll()
        let results = try await [first, second]

        #expect(results.allSatisfy { $0.outcome?.isCompleted == true })
        #expect(try await rig.store.messages(in: other.id).count == 2)
    }

    @Test("the conversation can be used again once its turn has finished")
    func conversationIsFreeAfterATurn() async throws {
        let rig = try await rig(responses: [.text("One."), .text("Two.")])
        _ = try await send("first", in: rig)
        let events = try await send("second", in: rig)
        #expect(events.text == "Two.")
    }

    // MARK: Title

    @Test(.spec("chat/automatic-title"))
    func automaticTitle() async throws {
        let rig = try await rig(responses: [.text("Okay.")])
        _ = try await send("remind me to buy milk tomorrow", in: rig)

        let title = try #require(try await rig.store.conversation(rig.conversationID)?.title)
        #expect(title.localizedCaseInsensitiveContains("buy milk"))
        #expect(title.count <= 40, "The title is short")
    }

    @Test("a long first message gets a shortened title and later messages don't change it")
    func titleIsShortAndStable() async throws {
        let rig = try await rig(responses: [.text("One."), .text("Two.")])
        let long = "please summarise the long document about the history of the roman empire and its aftermath"
        _ = try await send(long, in: rig)
        let title = try #require(try await rig.store.conversation(rig.conversationID)?.title)
        #expect(title.count <= 41)  // 40 plus an ellipsis

        _ = try await send("something else entirely", in: rig)
        #expect(try await rig.store.conversation(rig.conversationID)?.title == title)
    }

    // MARK: History

    @Test("a later turn sends the earlier turns, tool calls included, in order")
    func laterTurnSendsHistory() async throws {
        let lookup = FakeTool(name: "lookup")
        let rig = try await rig(
            tools: [lookup],
            responses: [
                .toolCall(name: "lookup", arguments: .object([:])), .text("First answer."), .text("Second answer."),
            ])
        _ = try await send("first question", in: rig)
        _ = try await send("second question", in: rig)

        let sent = try #require(rig.provider.requests.last).messages.filter { $0.role != .system }
        #expect(sent.map(\.role) == [.user, .assistant, .tool, .assistant, .user])
        #expect(sent[1].toolCalls.map(\.name) == ["lookup"], "The tool call is attached to an assistant message")
        #expect(sent[2].toolResult?.callID == sent[1].toolCalls.first?.id)
        #expect(sent.last?.content == "second question")
    }

    @Test("a failed assistant message is not sent back to the model")
    func failedMessagesAreNotReplayed() async throws {
        let rig = try await rig(responses: [.failure(.network), .text("Fine.")])
        _ = try? await send("first", in: rig)
        _ = try await send("second", in: rig)

        let sent = try #require(rig.provider.requests.last).messages.filter { $0.role != .system }
        #expect(sent.map(\.content) == ["first", "second"])
    }

    // MARK: Hand-off

    @Test("a handed-off turn is saved as needs handoff and resumes without repeating tools")
    func handoffAndResume() async throws {
        let lookup = FakeTool(name: "lookup") { _, _ in ToolOutput(forModel: .string("found")) }
        let rig = try await rig(
            tools: [lookup],
            responses: [
                .toolCall(name: "lookup", arguments: .object([:])),
                MockResponse(steps: [.text("Thinking… "), .delay(.seconds(600))]),
                .text("The answer."),
            ])

        let first = Task { try await send("go", in: rig, deadline: .seconds(10)) }
        let streaming = await eventually {
            (try? await rig.store.messages(in: rig.conversationID).last?.content) == "Thinking… "
        }
        #expect(streaming, "The partial answer is saved before the deadline passes")
        for _ in 0..<500 where !(await rig.clock.waitForSleepers(1, timeout: .milliseconds(20))) {}
        rig.clock.advance(by: .seconds(10))
        let handoff = try await first.value
        #expect(handoff.outcome?.checkpoint != nil)

        let afterHandoff = try await rig.store.messages(in: rig.conversationID)
        #expect(afterHandoff.map(\.role) == [.user, .tool, .assistant])
        #expect(afterHandoff.last?.status == .needsHandoff)
        #expect(afterHandoff.last?.content == "Thinking… ")

        let resumed = try await rig.runner.resume(rig.conversationID, surface: .app, deadline: nil).collectAll()

        #expect(lookup.calls.count == 1, "The completed tool is not run again")
        #expect(resumed.text == "The answer.")
        let saved = try await rig.store.messages(in: rig.conversationID)
        #expect(saved.last?.status == .complete)
        #expect(saved.last?.content == "The answer.")
    }

    @Test(.spec("tool-routing/a-resumed-siri-turn-keeps-its-tools"))
    func resumedTurnKeepsItsToolLimit() async throws {
        let lookup = FakeTool(name: "lookup") { _, _ in ToolOutput(forModel: .string("found")) }
        let other = FakeTool(name: "other")
        let rig = try await rig(
            tools: [lookup, other],
            responses: [
                .toolCall(name: "lookup", arguments: .object([:])),
                MockResponse(steps: [.text("Thinking… "), .delay(.seconds(600))]),
                .text("The answer."),
            ])
        let allowed: Set<ToolID> = [ToolID(pluginID: "test.plugin", toolName: "lookup")]

        let first = Task {
            try await rig.runner.run(
                TurnInput(
                    conversationID: rig.conversationID, text: "go", deadline: .seconds(10), allowedTools: allowed)
            ).collectAll()
        }
        let streaming = await eventually {
            (try? await rig.store.messages(in: rig.conversationID).last?.content) == "Thinking… "
        }
        #expect(streaming)
        for _ in 0..<500 where !(await rig.clock.waitForSleepers(1, timeout: .milliseconds(20))) {}
        rig.clock.advance(by: .seconds(10))
        #expect(try await first.value.outcome?.checkpoint != nil)
        #expect(
            try await rig.store.messages(in: rig.conversationID).first?.allowedTools == ["test.plugin.lookup"],
            "The limit is saved with the message that started the turn")

        _ = try await rig.runner.resume(rig.conversationID, surface: .app, deadline: nil).collectAll()

        let resumedRequest = try #require(rig.provider.requests.last)
        #expect(resumedRequest.tools.map(\.name) == ["lookup"], "Only the allowed tool is offered after the resume")
        #expect(!resumedRequest.webSearch)
    }

    @Test("a message sent after a limited turn can use every tool")
    func laterMessageIsNotLimited() async throws {
        let rig = try await rig(
            tools: [FakeTool(name: "lookup"), FakeTool(name: "other")], responses: [.text("One."), .text("Two.")])
        _ = try await rig.runner.run(
            TurnInput(
                conversationID: rig.conversationID, text: "limited",
                allowedTools: [ToolID(pluginID: "test.plugin", toolName: "lookup")])
        ).collectAll()
        _ = try await send("free", in: rig)

        let saved = try await rig.store.messages(in: rig.conversationID).filter { $0.role == .user }
        #expect(saved.map(\.allowedTools) == [["test.plugin.lookup"], nil])
        #expect(Set(try #require(rig.provider.requests.last).tools.map(\.name)) == ["lookup", "other"])
    }
}

@Suite("Conversation files")
struct ConversationFilesSniffingTests {
    @Test("the platform sniffs a stored original's first bytes and names its type, whatever the chat recorded")
    func sniffsTheOriginal() async {
        let store = FakeAttachmentStore()
        let photo = store.addImage("Photo 1", bytes: "%PDF-1.7 not really a photo")
        let gone = store.missingImage("Gone")
        let messages = [ChatMessage.user("look", attachments: [photo, gone])]

        let files = await ConversationTurnRunner.files(in: messages, reading: store)

        #expect(files.count == 2)
        let found = files.first { $0.id == photo.id }
        #expect(found?.typeIdentifier == "public.jpeg", "What the chat recorded is kept")
        #expect(found?.originalTypeIdentifier == "com.adobe.pdf", "What the bytes show is added")
        #expect(
            files.first { $0.id == gone.id }?.originalTypeIdentifier == nil, "A file that can't be read is unsniffed")
        let without = await ConversationTurnRunner.files(in: messages)
        #expect(without.allSatisfy { $0.originalTypeIdentifier == nil })
    }
}
