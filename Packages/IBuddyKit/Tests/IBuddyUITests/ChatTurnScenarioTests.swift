import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyUI

/// Keeps what Copy wrote, instead of the system clipboard.
@MainActor
final class RecordingClipboard: ClipboardWriting {
    private(set) var writes: [(markdown: String, plain: String)] = []

    func write(markdown: String, plain: String) { writes.append((markdown, plain)) }
}

/// What a turn shows while it runs and once it ends: the indicators, the tool status, the action row and what
/// VoiceOver hears.
@Suite("Chat turns")
@MainActor
struct ChatTurnScenarioTests {
    static let luna = ModelChoice(
        providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-6-luna", displayName: "GPT-6 Luna")
    static let device = ModelChoice(providerID: ProviderID.appleOnDevice.rawValue)

    static let call = ToolCall(id: "1", name: "list_reminders", arguments: .object([:]))
    static let run = ToolRun(
        call: call, toolID: nil, result: ToolResultPayload(callID: "1", name: "list_reminders", content: "{}"),
        attachments: [], actions: [], policy: .initial)

    struct Rig {
        let runner: PreviewTurnRunner
        let model: ChatModel
        let clipboard: RecordingClipboard
        let heard: Heard
    }

    /// What VoiceOver was told, in order.
    @MainActor final class Heard {
        var all: [String] = []
    }

    private func rig(_ scripts: [[PreviewTurnRunner.Step]] = []) -> Rig {
        let runner = PreviewTurnRunner(scripts: scripts)
        let clipboard = RecordingClipboard()
        let heard = Heard()
        let model = ChatModel(
            conversationID: UUID(), runner: runner, clipboard: clipboard, announce: { heard.all.append($0) })
        return Rig(runner: runner, model: model, clipboard: clipboard, heard: heard)
    }

    private func send(_ text: String, in rig: Rig) {
        rig.model.draft = text
        rig.model.send()
    }

    private func answers(_ model: ChatModel) -> [(item: ChatItem, context: AnswerContext)] {
        model.items.compactMap { item in model.answers[item.id].map { (item, $0) } }
    }

    // MARK: The action row

    @Test(.spec("chat/copy-an-answer"))
    func copyAnAnswer() async throws {
        let rig = rig([[.event(.text("**Milk** and `eggs`")), .event(.finished(.completed))]])
        send("what do I need?", in: rig)
        #expect(await eventually { !rig.model.isStreaming })

        let answer = try #require(answers(rig.model).first)
        #expect(answer.context.isLastOfTurn && answer.context.turnEnded, "The row shows under the finished answer")
        rig.model.copy(answer.context.turnText)

        let written = try #require(rig.clipboard.writes.last)
        #expect(written.markdown == "**Milk** and `eggs`", "The whole answer, as markdown")
        #expect(written.plain == "Milk and eggs", "…and as plain text")
    }

    @Test(.spec("chat/answer-with-a-tool-call-in-the-middle-shows-one-action-row-at-the-end"))
    func oneActionRowAtTheEnd() async throws {
        let rig = rig()
        send("what's on my reminders?", in: rig)
        rig.runner.emit(.text("Let me check."))
        rig.runner.emit(.toolStarted(Self.call, nil))
        rig.runner.emit(.toolFinished(Self.run))
        #expect(await eventually { rig.model.items.count == 2 })
        #expect(answers(rig.model).allSatisfy { !$0.context.turnEnded }, "No row after the first sentence")

        rig.runner.emit(.text("You have two."))
        rig.runner.emit(.finished(.completed))
        rig.runner.finish()
        #expect(await eventually { !rig.model.isStreaming })

        let rows = answers(rig.model).filter { $0.context.isLastOfTurn && $0.context.turnEnded }
        #expect(rows.map(\.item.assistantText) == ["You have two."], "One row, under the end of the answer")
        #expect(rows.first?.context.turnText == "Let me check.\n\nYou have two.", "Its Copy copies both parts")
    }

    @Test(.spec("chat/no-actions-while-streaming"))
    func noActionsWhileStreaming() async throws {
        let rig = rig()
        send("hello", in: rig)
        rig.runner.emit(.text("Hel"))
        #expect(await eventually { rig.model.items.last?.assistantText == "Hel" })

        #expect(answers(rig.model).count == 1)
        #expect(answers(rig.model).allSatisfy { !$0.context.turnEnded }, "No Copy or Share while it streams")
    }

    @Test(.spec("chat/stopped-answer-can-be-copied"))
    func stoppedAnswerCanBeCopied() async throws {
        let rig = rig()
        send("write a poem", in: rig)
        rig.runner.emit(.text("Roses are"))
        #expect(await eventually { rig.model.items.last?.assistantText == "Roses are" })

        rig.model.stop()

        let answer = try #require(answers(rig.model).first)
        #expect(answer.item.state == .stopped, "The note that it was stopped")
        #expect(answer.context.isLastOfTurn && answer.context.turnEnded, "…and the Copy and Share row")
        #expect(answer.context.turnText == "Roses are")
    }

    @Test(.spec("chat/copy-your-own-message"))
    func copyYourOwnMessage() async throws {
        let rig = rig()
        send("remind me to buy **milk**", in: rig)

        guard case .user(let text, _) = try #require(rig.model.items.first).content else {
            Issue.record("The first item is the user's message")
            return
        }
        rig.model.copyPlain(text)

        let written = try #require(rig.clipboard.writes.last)
        #expect(written.plain == "remind me to buy **milk**", "The message's text, as written")
    }

    // MARK: The model that answered

    @Test(.spec("chat/answer-from-a-different-model-than-the-title-shows"))
    func answerFromADifferentModel() async throws {
        // The conversation is on the device; this turn was answered by ChatGPT after a stop's offer.
        let rig = rig([
            [.event(.answeringModel(Self.luna)), .event(.text("Here you go.")), .event(.finished(.completed))]
        ])
        send("hello", in: rig)
        #expect(await eventually { !rig.model.isStreaming })

        #expect(answers(rig.model).first?.context.modelLabel == "GPT-6 Luna")
    }

    @Test(.spec("chat/answer-from-the-conversation-s-model"))
    func answerFromTheConversationsModel() async throws {
        let rig = rig([[.event(.answeringModel(Self.device)), .event(.text("Hi.")), .event(.finished(.completed))]])
        send("hello", in: rig)
        #expect(await eventually { !rig.model.isStreaming })

        #expect(answers(rig.model).first?.context.modelLabel == "On this iPhone")
    }

    // MARK: Indicators

    @Test(.spec("chat/thinking-before-the-first-words"))
    func thinkingBeforeTheFirstWords() async throws {
        let rig = rig()
        send("hello", in: rig)

        #expect(rig.model.isThinking, "The thinking indicator shows where the answer will appear")
        #expect(rig.heard.all == ["IBuddy is thinking"], "VoiceOver hears it once")
    }

    @Test(.spec("chat/marker-while-streaming"))
    func markerWhileStreaming() async throws {
        let rig = rig()
        send("hello", in: rig)
        rig.runner.emit(.text("Hel"))
        #expect(await eventually { rig.model.items.last?.assistantText == "Hel" })

        #expect(!rig.model.isThinking, "The text replaces the thinking indicator")
        #expect(rig.model.items.last?.state == .streaming, "…and the streaming marker follows it")
    }

    @Test(.spec("chat/after-a-tool-finishes-and-before-text-the-thinking-indicator-returns"))
    func thinkingReturnsAfterATool() async throws {
        let rig = rig()
        send("what's on my reminders?", in: rig)
        rig.runner.emit(.toolStarted(Self.call, nil))
        rig.runner.emit(.toolStatus("Checking Reminders…"))
        #expect(await eventually { rig.model.toolActivity != nil })
        #expect(!rig.model.isThinking)

        rig.runner.emit(.toolFinished(Self.run))

        #expect(await eventually { rig.model.toolActivity == nil })
        #expect(rig.model.isThinking, "The status is replaced by the thinking indicator")
    }

    @Test(.spec("chat/with-voiceover-a-turn-with-a-tool-announces-each-step-once"))
    func eachStepIsAnnouncedOnce() async throws {
        let rig = rig([
            [
                .event(.toolStarted(Self.call, nil)), .event(.toolStatus("Checking Reminders…")),
                .event(.toolFinished(Self.run)), .event(.text("You ")), .event(.text("have ")),
                .event(.text("two.")), .event(.finished(.completed)),
            ]
        ])
        send("what's on my reminders?", in: rig)
        #expect(await eventually { !rig.model.isStreaming })

        #expect(rig.heard.all == ["IBuddy is thinking", "Checking Reminders…", "IBuddy answered"])
    }

    @Test(.spec("chat/indicator-goes-away-on-failure"))
    func indicatorGoesAwayOnFailure() async throws {
        let rig = rig()
        send("hello", in: rig)
        #expect(rig.model.isThinking)

        rig.runner.fail(ProviderError.unavailable(.modelNotReady))

        #expect(await eventually { rig.model.canRetry })
        #expect(!rig.model.isThinking, "The indicator goes away")
        guard case .error = rig.model.items.last?.content else {
            Issue.record("The error takes its place, with Retry")
            return
        }
    }

    // MARK: Tool status

    @Test(.spec("chat/status-while-checking-reminders"))
    func statusWhileCheckingReminders() async throws {
        let rig = rig()
        send("what's on my reminders?", in: rig)
        rig.runner.emit(.toolStarted(Self.call, nil))
        rig.runner.emit(.toolStatus("Checking Reminders…"))

        #expect(await eventually { rig.model.toolActivity == .running("Checking Reminders…") })
        #expect(!rig.model.isThinking, "The status takes the thinking indicator's place")

        rig.runner.emit(.toolFinished(Self.run))
        #expect(await eventually { rig.model.toolActivity == nil }, "…until the tool returns")
    }

    @Test(.spec("chat/status-while-waiting-for-confirmation"))
    func statusWhileWaitingForConfirmation() async throws {
        let rig = rig()
        send("remind me to buy milk", in: rig)
        rig.runner.emit(.toolStarted(Self.call, nil))
        rig.runner.emit(.toolStatus("Adding a reminder…"))
        rig.runner.emit(
            .confirmationNeeded(
                ConfirmationRequest(
                    toolID: ToolID(pluginID: "reminders", toolName: "add"), summary: "Add", allowsAlwaysAllow: true)))

        #expect(await eventually { rig.model.toolActivity == .confirming }, "It says it is waiting for confirmation")
        #expect(rig.heard.all.last == "Waiting for your confirmation")
    }

    // MARK: Scrolling

    @Test(.spec("design-system/jump-to-latest-with-reduce-motion"))
    func jumpToLatestWithReduceMotion() {
        #expect(ChatView.jumpAnimation(reduceMotion: true) == nil, "It moves to the latest message without scrolling")
        #expect(ChatView.jumpAnimation(reduceMotion: false) != nil, "Without Reduce Motion it scrolls")
    }

    /// The scroll geometry of a short conversation and of a long one scrolled to the end, as an iPhone reports them:
    /// the navigation bar and the composer are insets, and a short conversation is pushed down by its top inset.
    ///
    /// Both are at the bottom, so neither shows the jump button.
    @Test("the end of a conversation counts as the bottom, with the navigation bar and the composer as insets")
    func bottomCountsTheInsets() {
        let short = ScrollGeometry(
            contentOffset: CGPoint(x: 0, y: -513), contentSize: CGSize(width: 402, height: 213),
            contentInsets: EdgeInsets(top: 513, leading: 0, bottom: 148, trailing: 0),
            containerSize: CGSize(width: 402, height: 610))
        let longAtTheEnd = ScrollGeometry(
            contentOffset: CGPoint(x: 0, y: 5535), contentSize: CGSize(width: 402, height: 6261),
            contentInsets: EdgeInsets(top: 116, leading: 0, bottom: 148, trailing: 0),
            containerSize: CGSize(width: 402, height: 610))
        var scrolledUp = longAtTheEnd
        scrolledUp.contentOffset.y -= 200

        #expect(ChatView.isAtBottom(short), "A conversation shorter than the screen is at its end")
        #expect(ChatView.isAtBottom(longAtTheEnd), "A long conversation scrolled to its end is at the bottom")
        #expect(!ChatView.isAtBottom(scrolledUp), "Scrolled up by more than a line, it isn't")
    }
}
