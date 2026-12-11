import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// One token per character, so the arithmetic in a test is easy to follow.
private struct CharacterEstimator: TokenEstimator {
    func estimateTokens(in text: String) -> Int { text.count }
}

private func filler(_ label: String, length: Int = 100) -> String {
    label + String(repeating: ".", count: max(0, length - label.count))
}

/// A conversation of `count` earlier messages, alternating user and assistant, oldest first.
private func history(_ count: Int, length: Int = 100) -> [ChatMessage] {
    (0..<count).map { index in
        index.isMultiple(of: 2)
            ? .user(filler("question \(index) ", length: length))
            : .assistant(filler("answer \(index) ", length: length))
    }
}

@Suite("ContextBudget (function)")
struct ContextBudgetFunctionTests {
    private let budget = ContextBudget(estimator: CharacterEstimator())

    @Test("everything is kept when it fits")
    func everythingFits() throws {
        let messages = history(4) + [.user("now")]
        let fitted = try budget.fit(system: "sys", messages: messages, tools: [], window: 10_000, margin: 0.1)
        #expect(fitted.messages == [.system("sys")] + messages)
        #expect(fitted.droppedMessages == 0 && fitted.truncatedResults == 0)
    }

    @Test("a window of zero means unlimited")
    func zeroWindowIsUnlimited() throws {
        let messages = history(50) + [.user("now")]
        let fitted = try budget.fit(system: "sys", messages: messages, tools: [], window: 0, margin: 0.1)
        #expect(fitted.messages.count == 52)
    }

    @Test(.spec("context-budget/tool-definitions-count-toward-the-budget"))
    func toolDefinitionsCountTowardTheBudget() throws {
        let messages = history(6) + [.user("now")]  // about 650 tokens
        let window = 1_000  // 900 after the margin
        let without = try budget.fit(system: "sys", messages: messages, tools: [], window: window, margin: 0.1)
        #expect(without.droppedMessages == 0, "The history alone fits")

        let bulky = ToolDefinition(
            name: "big_tool", description: String(repeating: "d", count: 400),
            parameters: .object(properties: ["q": .string(description: String(repeating: "q", count: 100))]))
        let with = try budget.fit(system: "sys", messages: messages, tools: [bulky], window: window, margin: 0.1)

        #expect(with.droppedMessages > 0, "History plus tool definitions doesn't fit, so older history goes")
        #expect(with.messages.last == .user("now"))
    }

    @Test("the oldest messages go first and what stays is a contiguous run ending at the current message")
    func oldestFirst() throws {
        let past = history(20)
        let fitted = try budget.fit(
            system: "sys", messages: past + [.user("now")], tools: [], window: 1_000, margin: 0.1)

        let kept = Array(fitted.messages.dropFirst())
        #expect(kept.last == .user("now"))
        let keptHistory = Array(kept.dropLast())
        #expect(!keptHistory.isEmpty && keptHistory.count < past.count)
        #expect(keptHistory == Array(past.suffix(keptHistory.count)), "The newest history is what remains")
        #expect(fitted.droppedMessages == past.count - keptHistory.count)
        #expect(budget.tokens(of: fitted.messages) <= 900)
    }

    @Test("trimming never leaves a tool result without the assistant message that asked for it")
    func trimmingKeepsToolPairs() throws {
        let call = ToolCall(id: "c1", name: "lookup", arguments: .object([:]))
        let past: [ChatMessage] = [
            .user(filler("old ", length: 300)),
            .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "lookup", content: filler("result ", length: 300))),
            .assistant(filler("done ", length: 100)),
            .user(filler("next ", length: 50)),
            .assistant(filler("fine ", length: 50)),
        ]
        // Room for the last two messages and the current one, but not for the tool pair as well.
        let fitted = try budget.fit(
            system: "sys", messages: past + [.user("now")], tools: [], window: 300, margin: 0.1)

        let roles = fitted.messages.map(\.role)
        #expect(roles.first == .system)
        #expect(roles.dropFirst().first == .user, "The history starts with a user message")
        for (index, message) in fitted.messages.enumerated() where message.role == .tool {
            #expect(fitted.messages[index - 1].role == .assistant || fitted.messages[index - 1].role == .tool)
        }
    }

    @Test(.spec("context-budget/current-turn-is-never-trimmed"))
    func currentTurnIsNeverTrimmed() throws {
        let call = ToolCall(id: "c1", name: "lookup", arguments: .object([:]))
        let turn: [ChatMessage] = [
            .user("now"), .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "lookup", content: "found it")),
        ]
        let fitted = try budget.fit(system: "sys", messages: history(30) + turn, tools: [], window: 500, margin: 0.1)

        #expect(Array(fitted.messages.suffix(3)) == turn, "The current turn is kept whole")
        #expect(fitted.droppedMessages > 0)
    }

    @Test(.spec("context-budget/huge-tool-result"))
    func hugeToolResultIsTruncated() throws {
        let call = ToolCall(id: "c1", name: "lookup", arguments: .object([:]))
        let huge = String(repeating: "x", count: 20_000)
        let turn: [ChatMessage] = [
            .user("now"), .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "lookup", content: huge)),
        ]
        let fitted = try budget.fit(system: "sys", messages: turn, tools: [], window: 1_000, margin: 0.1)

        let result = try #require(fitted.messages.last?.toolResult)
        #expect(result.content.count < huge.count)
        #expect(result.content.contains("[truncated:"), "The model is told it was truncated")
        #expect(result.callID == "c1" && result.name == "lookup")
        #expect(fitted.truncatedResults == 1)
        #expect(budget.tokens(of: fitted.messages) <= 900)
        #expect(fitted.messages.last?.content == result.content, "The message and its payload agree")
    }

    @Test("the notice says how many characters were left out")
    func truncationNoticeCountsOmittedCharacters() throws {
        let text = String(repeating: "y", count: 5_000)
        let turn: [ChatMessage] = [
            .user("now"), .assistant("", toolCalls: [ToolCall(id: "c", name: "t", arguments: .object([:]))]),
            .tool(ToolResultPayload(callID: "c", name: "t", content: text)),
        ]
        let fitted = try budget.fit(system: "s", messages: turn, tools: [], window: 500, margin: 0.1)
        let content = try #require(fitted.messages.last?.content)
        let kept = content.prefix { $0 == "y" }.count
        #expect(content.hasSuffix("[truncated: \(5_000 - kept) characters omitted]"))
    }

    @Test(.spec("context-budget/message-alone-too-long"))
    func messageAloneTooLong() {
        #expect(throws: ProviderError.contextTooLong) {
            try budget.fit(
                system: "sys", messages: [.user(String(repeating: "m", count: 5_000))], tools: [], window: 1_000,
                margin: 0.1)
        }
    }

    @Test("a system message and tool definitions that alone exceed the window fail clearly")
    func protectedContentTooLong() {
        #expect(throws: ProviderError.contextTooLong) {
            try budget.fit(
                system: String(repeating: "s", count: 2_000), messages: [.user("hi")], tools: [], window: 1_000,
                margin: 0.1)
        }
    }

    @Test("a larger margin keeps less")
    func largerMarginKeepsLess() throws {
        let messages = history(20) + [.user("now")]
        let tight = try budget.fit(system: "sys", messages: messages, tools: [], window: 1_500, margin: 0.1)
        let tighter = try budget.fit(
            system: "sys", messages: messages, tools: [], window: 1_500, margin: ContextBudget.retryMargin)
        #expect(tighter.messages.count < tight.messages.count)
    }
}

@Suite("ContextBudget (in a turn)")
struct ContextBudgetTurnTests {
    private func orchestrator(
        _ provider: any LLMProvider, tools: [any AssistantTool] = []
    ) -> Orchestrator {
        makeOrchestrator(
            catalog: makeCatalog(tools), provider: provider, confirmations: RecordingConfirmationPresenter())
    }

    private func turn(_ past: [ChatMessage], _ text: String = "final question") -> TurnRequest {
        TurnRequest(messages: past + [.user(text)])
    }

    @Test(.spec("context-budget/long-history-is-trimmed-oldest-first"))
    func longHistoryIsTrimmedOldestFirst() async throws {
        let provider = MockProvider(capabilities: .mock(contextWindowTokens: 900), responses: [.text("ok")])
        let past = history(40)

        let events = try await orchestrator(provider).run(turn(past)).collectAll()

        #expect(events.outcome?.isCompleted == true, "The provider accepted the request")
        let sent = try #require(provider.requests.first).messages
        let keptHistory = Array(sent.dropFirst().dropLast())
        #expect(sent.first?.role == .system)
        #expect(sent.last?.content == "final question", "The current message is always included")
        #expect(!keptHistory.isEmpty && keptHistory.count < past.count, "Older messages were left out")
        #expect(keptHistory == Array(past.suffix(keptHistory.count)), "…oldest first")
    }

    @Test("the current turn's tool call and result survive trimming in the follow-up request")
    func currentTurnSurvivesTrimming() async throws {
        let lookup = FakeTool(name: "lookup") { _, _ in ToolOutput(forModel: .string("found it")) }
        let provider = MockProvider(
            capabilities: .mock(contextWindowTokens: 900),
            responses: [.toolCall(name: "lookup", arguments: .object([:])), .text("done")])

        let events = try await orchestrator(provider, tools: [lookup]).run(turn(history(40))).collectAll()

        #expect(events.outcome?.isCompleted == true)
        let followUp = try #require(provider.requests.last).messages
        #expect(followUp.suffix(3).map(\.role) == [.user, .assistant, .tool])
        #expect(followUp.suffix(3).first?.content == "final question")
        #expect(followUp.count < 43, "History was still trimmed")
    }

    @Test(.spec("context-budget/message-alone-too-long"))
    func messageAloneTooLongFailsBeforeSending() async throws {
        let provider = MockProvider(capabilities: .mock(contextWindowTokens: 900), responses: [.text("never")])
        let request = turn([], String(repeating: "word ", count: 2_000))

        await #expect(throws: ProviderError.contextTooLong) {
            try await orchestrator(provider).run(request).collectAll()
        }
        #expect(provider.requests.isEmpty, "An oversized request is never sent")
        #expect(provider.finishedTurns.count == 1)
    }

    @Test(.spec("context-budget/huge-tool-result"))
    func hugeToolResultReachesTheModelTruncated() async throws {
        let huge = String(repeating: "lorem ipsum ", count: 3_000)
        let lookup = FakeTool(name: "lookup") { _, _ in ToolOutput(forModel: .string(huge)) }
        let provider = MockProvider(
            capabilities: .mock(contextWindowTokens: 900),
            responses: [.toolCall(name: "lookup", arguments: .object([:])), .text("summary")])

        let events = try await orchestrator(provider, tools: [lookup]).run(turn([])).collectAll()

        #expect(events.outcome?.isCompleted == true, "The turn does not fail")
        let result = try #require(provider.requests.last?.messages.compactMap(\.toolResult).first)
        #expect(result.content.contains("[truncated:"))
        #expect(result.content.count < huge.count)
        let kept = events.toolRuns.first?.result.content
        #expect(kept == String(data: try JSONEncoder().encode(huge), encoding: .utf8), "The saved result is whole")
    }

    @Test(.spec("context-budget/provider-still-reports-context-too-long"))
    func providerStillReportsContextTooLong() async throws {
        let provider = MockProvider(
            capabilities: .mock(contextWindowTokens: 2_000),
            responses: [.failure(.contextTooLong), .text("fine now")])
        let past = history(40)

        let events = try await orchestrator(provider).run(turn(past)).collectAll()

        #expect(provider.requests.count == 2, "Retried once")
        #expect(events.text == "fine now")
        let first = try #require(provider.requests.first).messages.count
        let second = try #require(provider.requests.last).messages.count
        #expect(second < first, "The retry is tighter")
    }

    @Test("if the retry is rejected too, the turn fails with the context-too-long message")
    func retryRejectedFails() async throws {
        let provider = MockProvider(
            capabilities: .mock(contextWindowTokens: 2_000),
            responses: [.failure(.contextTooLong), .failure(.contextTooLong), .text("never")])

        await #expect(throws: ProviderError.contextTooLong) {
            try await orchestrator(provider).run(turn(history(40))).collectAll()
        }
        #expect(provider.requests.count == 2, "Only one retry")
        #expect(ProviderError.contextTooLong.userMessage.isEmpty == false)
    }

    @Test(.spec("context-budget/re-routed-turn-fits-the-smaller-window"))
    func reRoutedTurnFitsTheSmallerWindow() async throws {
        let lookup = FakeTool(name: "lookup") { _, _ in ToolOutput(forModel: .string("found")) }
        let provider = ShrinkingProvider(
            large: 6_000, small: 900,
            responses: [.toolCall(name: "lookup", arguments: .object([:])), .text("done")])

        let events = try await orchestrator(provider, tools: [lookup]).run(turn(history(40))).collectAll()

        #expect(events.outcome?.isCompleted == true, "The smaller provider accepted the next request")
        let sizes = provider.sentMessageCounts
        #expect(sizes.count == 2)
        #expect(sizes[1] < sizes[0], "The request after the switch is fitted to the smaller window")
    }
}

/// A provider whose window shrinks after its first answer, like a turn moving to a smaller model.
private final class ShrinkingProvider: LLMProvider, Sendable {
    let id: ProviderID = "shrinking"
    let displayName = "Shrinking"
    private let inner: MockProvider
    private let windows: (large: Int, small: Int)
    private let calls = Mutex(0)
    private let counts = Mutex<[Int]>([])

    init(large: Int, small: Int, responses: [MockResponse]) {
        windows = (large, small)
        inner = MockProvider(capabilities: .mock(contextWindowTokens: 1_000_000), responses: responses)
    }

    var capabilities: ProviderCapabilities {
        .mock(contextWindowTokens: calls.withLock { $0 } == 0 ? windows.large : windows.small)
    }

    var sentMessageCounts: [Int] { counts.withLock { $0 } }

    func availability() async -> ProviderAvailability { .available }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error> {
        let window = capabilities.contextWindowTokens
        calls.withLock { $0 += 1 }
        counts.withLock { $0.append(request.messages.count) }
        let tokens = request.messages.reduce(0) { $0 + ConservativeTokenEstimator().estimateTokens(in: $1.content) }
        if tokens > window { return AsyncThrowingStream { $0.finish(throwing: ProviderError.contextTooLong) } }
        return inner.stream(request)
    }
}
