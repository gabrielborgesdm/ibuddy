import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyUI

/// Waits for `condition`, checking every few milliseconds, and returns whether it held in time.
///
/// The limit is generous because the Simulator runs these beside the snapshot tests, which hold the main actor. A
/// condition that holds returns at once, so passing tests don't wait for it.
@MainActor
func eventually(timeout: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@Suite("ChatModel")
@MainActor
struct ChatModelTests {
    private let conversationID = UUID()

    private func model(_ runner: PreviewTurnRunner) -> ChatModel {
        ChatModel(conversationID: conversationID, runner: runner)
    }

    @Test(.spec("chat/streaming-answer"))
    func streamingAnswer() async throws {
        let runner = PreviewTurnRunner()
        let model = model(runner)

        model.draft = "hello"
        model.send()

        #expect(await eventually { model.isStreaming }, "The send control becomes stop")
        #expect(model.draft.isEmpty)
        #expect(runner.inputs.map(\.text) == ["hello"])
        #expect(runner.inputs.first?.conversationID == conversationID)
        #expect(model.items.count == 1)

        runner.emit(.text("Hel"))
        #expect(await eventually { model.items.last?.assistantText == "Hel" }, "The assistant message appears")
        #expect(model.items.last?.state == .streaming)
        runner.emit(.text("lo"))
        #expect(await eventually { model.items.last?.assistantText == "Hello" }, "…and grows")
        #expect(model.items.count == 2)
        #expect(model.isStreaming)

        runner.emit(.finished(.completed))
        runner.finish()
        #expect(await eventually { !model.isStreaming }, "The send control returns")
        #expect(model.items.last?.state == .complete)
        #expect(!model.canRetry)
    }

    @Test(.spec("chat/stop-a-streaming-answer"))
    func stopAStreamingAnswer() async throws {
        let runner = PreviewTurnRunner()
        let model = model(runner)
        model.draft = "write a poem"
        model.send()
        runner.emit(.text("Roses are"))
        #expect(await eventually { model.items.last?.assistantText == "Roses are" })

        model.stop()

        #expect(!model.isStreaming, "The send control returns")
        #expect(model.items.last?.assistantText == "Roses are", "The partial answer is kept")
        #expect(model.items.last?.state == .stopped, "…and marked as stopped")
        #expect(await eventually { runner.cancelledCount == 1 }, "The turn is told to stop")
    }

    @Test(.spec("context-budget/long-pdf-with-the-on-device-model"))
    func conversationShowsHowMuchOfAFileWasRead() async throws {
        let runner = PreviewTurnRunner()
        let model = model(runner)
        model.draft = "summarize this"
        model.send()
        let notice = TruncationNotice(
            files: [.init(filename: "lease.pdf", includedCharacters: 9_000, totalCharacters: 30_000)],
            largerModelName: "GPT-6 Luna")

        runner.emit(.attachmentsTruncated(notice))
        runner.emit(.text("It is a lease."))

        #expect(await eventually { model.items.last?.assistantText == "It is a lease." })
        let shown = model.items.compactMap { if case .truncation(let shown) = $0.content { shown } else { nil } }
        #expect(shown == [notice], "The conversation shows the note before the answer")
        #expect(
            TruncationNote.lines(for: notice) == [
                "Only part of lease.pdf was read: \(9_000.formatted()) of \(30_000.formatted()) characters.",
                "GPT-6 Luna can read more.",
            ], "It says how much was read and names the model with a larger window")
    }

    @Test("while an answer streams, earlier turns keep their actions and the streaming turn's wait for its end")
    func actionsWhileAnAnswerStreams() async throws {
        let runner = PreviewTurnRunner(scripts: [[.event(.text("One.")), .event(.finished(.completed))]])
        let model = model(runner)
        model.draft = "first"
        model.send()
        #expect(await eventually { !model.isStreaming })
        let first = try #require(model.items.last?.id)

        model.draft = "second"
        model.send()
        runner.emit(.text("Two "))
        #expect(await eventually { model.items.last?.assistantText == "Two " })
        runner.emit(.text("parts."))
        #expect(await eventually { model.items.last?.assistantText == "Two parts." })
        let second = try #require(model.items.last?.id)

        #expect(model.answers[first]?.turnEnded == true && model.answers[first]?.turnText == "One.")
        #expect(model.answers[second]?.turnEnded == false, "Copy and Share wait for the turn to end")

        runner.emit(.finished(.completed))
        runner.finish()
        #expect(await eventually { !model.isStreaming })
        #expect(model.answers[second]?.turnText == "Two parts." && model.answers[second]?.isLastOfTurn == true)
        #expect(model.answers[first]?.turnText == "One.", "The earlier turn is unchanged")
    }

    @Test(.spec("chat/select-part-of-an-answer"))
    func selectTextShowsTheAnswerWithoutItsMarkdown() {
        #expect(ChatModel.plainText(of: "Rent is **due** on the *first*.") == "Rent is due on the first.")
    }

    @Test("a conversation that stopped before its answer was finished offers to continue")
    func unfinishedConversationOffersContinue() {
        let runner = PreviewTurnRunner()
        let finished = ChatModel(
            conversationID: UUID(), runner: runner,
            history: [ChatItem(content: .user("hi")), ChatItem(content: .assistant("Hello."))])
        #expect(!finished.canRetry, "A finished answer has nothing to continue")

        let handedOff = ChatModel(
            conversationID: UUID(), runner: runner,
            history: [ChatItem(content: .user("hi")), ChatItem(content: .assistant("Hel"), state: .stopped)])
        #expect(handedOff.canRetry, "A partial answer can be continued")

        let unanswered = ChatModel(conversationID: UUID(), runner: runner, history: [ChatItem(content: .user("hi"))])
        #expect(unanswered.canRetry, "A message that was never answered can be continued")

        #expect(!ChatModel(conversationID: UUID(), runner: runner).canRetry, "A new conversation has nothing")
    }

    @Test(.spec("chat/turn-fails-and-is-retried"))
    func turnFailsAndIsRetried() async throws {
        let runner = PreviewTurnRunner()
        let model = model(runner)
        model.draft = "hello"
        model.send()
        let failure = ProviderError.unavailable(.modelNotReady)
        runner.fail(failure)

        #expect(await eventually { model.canRetry })
        #expect(!model.isStreaming)
        guard case .error(let message) = model.items.last?.content else {
            Issue.record("The conversation shows the error")
            return
        }
        #expect(message == userMessage(for: failure), "The user-presentable message is shown")

        // The model becomes available, and the user taps retry.
        model.retry()

        #expect(await eventually { model.isStreaming })
        #expect(runner.resumeCount == 1, "The same message is answered again")
        #expect(runner.inputs.count == 1, "…without being added to the conversation a second time")
        #expect(!model.canRetry)
        runner.emit(.text("Hi!"))
        runner.finish()
        #expect(await eventually { !model.isStreaming })
        #expect(model.items.map(\.assistantText) == [nil, "Hi!"], "The error is replaced by the answer")
    }

    @Test("a blank draft isn't sent")
    func blankDraftIsIgnored() async {
        let runner = PreviewTurnRunner()
        let model = model(runner)
        model.draft = "  \n "
        model.send()
        #expect(runner.inputs.isEmpty)
        #expect(!model.isStreaming)
    }

    @Test("a message can't be sent while an answer is streaming")
    func noSecondTurnWhileStreaming() async {
        let runner = PreviewTurnRunner()
        let model = model(runner)
        model.draft = "one"
        model.send()
        #expect(await eventually { model.isStreaming })

        model.draft = "two"
        model.send()

        #expect(runner.inputs.map(\.text) == ["one"])
        #expect(model.draft == "two", "What the user typed isn't lost")
    }

    @Test("a tool's cards and actions appear between the answers")
    func toolCardsAppear() async throws {
        let card = IBuddyPluginSDK.Attachment(kind: "reminders.card", title: "Reminders")
        let call = ToolCall(id: "1", name: "list_reminders", arguments: .object([:]))
        let run = ToolRun(
            call: call, toolID: nil,
            result: ToolResultPayload(callID: "1", name: "list_reminders", content: "{}"), attachments: [card],
            actions: [.openSettings], policy: .initial)
        let runner = PreviewTurnRunner(scripts: [
            [
                .event(.text("Checking.")), .event(.toolStarted(call, nil)), .event(.toolFinished(run)),
                .event(.text("You have one.")), .event(.finished(.completed)),
            ]
        ])
        let model = model(runner)

        model.draft = "what's on my reminders?"
        model.send()

        #expect(await eventually { !model.isStreaming && model.items.count == 4 })
        #expect(model.items.map(\.assistantText) == [nil, "Checking.", nil, "You have one."])
        guard model.items.count > 2, case .attachments(let cards, let actions) = model.items[2].content else {
            Issue.record("The third item is the card")
            return
        }
        #expect(cards == [card])
        #expect(actions == [.openSettings])
    }

    @Test(.spec("chat/new-conversation-shows-the-whole-thread"))
    func newConversationShowsTheWholeThread() async throws {
        let runner = PreviewTurnRunner(scripts: [
            [.event(.text("First answer.")), .event(.finished(.completed))],
            [.event(.text("Second answer.")), .event(.finished(.completed))],
        ])
        let model = model(runner)

        model.draft = "first question"
        model.send()
        #expect(await eventually { !model.isStreaming && model.items.count == 2 })
        model.draft = "second question"
        model.send()
        #expect(await eventually { !model.isStreaming && model.items.count == 4 })

        #expect(
            model.items.map(\.shownText) == ["first question", "First answer.", "second question", "Second answer."])
        // Reopened from history, the same messages give the same items.
        let reopened = ChatModel(conversationID: conversationID, runner: PreviewTurnRunner(), history: model.items)
        #expect(reopened.items.map(\.shownText) == model.items.map(\.shownText))
    }

    @Test("a conversation that is opened shows what it saved")
    func historyIsShown() {
        let model = ChatModel(
            conversationID: conversationID, runner: PreviewTurnRunner(),
            history: [ChatItem(content: .user("hi")), ChatItem(content: .assistant("Hello"))])
        #expect(model.items.count == 2)
    }
}

extension ChatItem {
    /// The text of a user or assistant item.
    fileprivate var shownText: String? {
        switch content {
        case .user(let text, _), .assistant(let text): text
        default: nil
        }
    }
}
