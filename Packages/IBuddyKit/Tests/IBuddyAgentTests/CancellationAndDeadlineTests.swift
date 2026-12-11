import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

@Suite("Cancellation and deadlines")
struct CancellationAndDeadlineTests {
    private func orchestrator(
        _ provider: MockProvider, tools: [any AssistantTool] = [], clock: FakeClock = FakeClock(),
        presenter: any ConfirmationPresenter = RecordingConfirmationPresenter()
    ) -> Orchestrator {
        makeOrchestrator(catalog: makeCatalog(tools), provider: provider, confirmations: presenter, clock: clock)
    }

    /// Waits until `condition` holds, up to five seconds.
    private func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
        for _ in 0..<500 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    // MARK: Cancellation

    @Test(.spec("agent/cancel-while-streaming-text"))
    func cancelWhileStreamingText() async throws {
        let provider = MockProvider(responses: [.slowText(fragments: 50, every: .seconds(30))])
        let turn = TurnRequest(messages: [.user("go")])
        let orchestrator = orchestrator(provider)
        let received = Mutex<[String]>([])

        let reader = Task {
            for try await event in await orchestrator.run(turn) {
                if case .text(let text) = event {
                    received.withLock { $0.append(text) }
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }
        _ = try? await reader.value

        #expect(received.withLock { $0 } == ["part 0 "], "Streaming stops after the cancel")
        #expect(await eventually { provider.finishedTurns == [turn.turnID] }, "The provider is released promptly")
        #expect(provider.requests.count == 1)
    }

    @Test(.spec("agent/cancel-before-a-pending-tool-runs"))
    func cancelBeforeAPendingToolRuns() async throws {
        let write = FakeTool(name: "write_it", effect: .write)
        let provider = MockProvider(responses: [
            .toolCall(name: "write_it", arguments: .object([:])), .text("never"),
        ])
        let turn = TurnRequest(messages: [.user("go")])
        // The user cancels while the confirmation is up: the tool has been requested but hasn't run.
        let presenter = RecordingConfirmationPresenter { try? await Task.sleep(for: .seconds(60)) }
        let orchestrator = orchestrator(provider, tools: [write], presenter: presenter)

        let reader = Task {
            for try await event in await orchestrator.run(turn) {
                if case .confirmationNeeded = event { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        _ = try? await reader.value

        #expect(await eventually { provider.finishedTurns == [turn.turnID] })
        #expect(write.calls.isEmpty, "The tool never runs")
        #expect(provider.requests.count == 1)
    }

    // MARK: Deadline

    @Test(.spec("agent/deadline-passes-mid-turn"))
    func deadlinePassesMidTurn() async throws {
        let clock = FakeClock()
        let provider = MockProvider(responses: [
            MockResponse(steps: [.text("Part one. "), .delay(.seconds(600)), .text("never")])
        ])
        let turn = TurnRequest(messages: [.user("go")], deadline: .seconds(10))
        let stream = await orchestrator(provider, clock: clock).run(turn)

        let events = Task { try await stream.collectAll() }
        #expect(await clock.waitForSleepers(1), "The deadline is waiting on the clock")
        clock.advance(by: .seconds(10))
        let result = try await events.value

        #expect(result.text == "Part one. ", "The caller receives the partial answer")
        let checkpoint = try #require(result.outcome?.checkpoint, "…marked needs handoff")
        #expect(checkpoint.messages == [.user("go")])
        #expect(provider.finishedTurns == [turn.turnID])
    }

    @Test(.spec("agent/resumed-turn-does-not-repeat-completed-tools"))
    func resumedTurnDoesNotRepeatCompletedTools() async throws {
        let clock = FakeClock()
        let lookup = FakeTool(name: "lookup") { _, _ in ToolOutput(forModel: .string("found it")) }
        let provider = MockProvider(responses: [
            .toolCall(name: "lookup", arguments: .object([:])),
            MockResponse(steps: [.delay(.seconds(600))]),
            .text("Here is the answer."),
        ])
        let first = TurnRequest(messages: [.user("go")], deadline: .seconds(10))
        let orchestrator = orchestrator(provider, tools: [lookup], clock: clock)

        let run = Task { try await orchestrator.run(first).collectAll() }
        #expect(await eventually { provider.requests.count == 2 }, "The tool ran and the model is thinking")
        #expect(await clock.waitForSleepers(1))
        clock.advance(by: .seconds(10))
        let handoff = try await run.value
        let checkpoint = try #require(handoff.outcome?.checkpoint)

        let resumed = TurnRequest(messages: checkpoint.messages)
        let events = try await orchestrator.run(resumed).collectAll()

        #expect(lookup.calls.count == 1, "Tools that completed are not run again")
        #expect(events.text == "Here is the answer.")
        #expect(events.outcome?.isCompleted == true)
        let seen = try #require(provider.requests.last)
        #expect(toolResults(in: seen).map(\.content) == ["\"found it\""], "The model sees the saved result")
    }

    @Test("a handoff mid-way through several calls keeps only the calls that completed")
    func handoffKeepsOnlyCompletedCalls() async throws {
        let clock = FakeClock()
        let slowGate = Gate()
        let first = FakeTool(name: "first") { _, _ in ToolOutput(forModel: .string("one")) }
        let second = FakeTool(name: "second") { _, _ in
            await slowGate.wait()
            return ToolOutput(forModel: .string("two"))
        }
        let third = FakeTool(name: "third")
        let provider = MockProvider(responses: [
            .toolCalls([("first", .object([:])), ("second", .object([:])), ("third", .object([:]))])
        ])
        let turn = TurnRequest(messages: [.user("go")], deadline: .seconds(10))
        let orchestrator = orchestrator(provider, tools: [first, second, third], clock: clock)

        let run = Task { try await orchestrator.run(turn).collectAll() }
        #expect(await eventually { second.calls.count == 1 }, "The second tool is running")
        #expect(await clock.waitForSleepers(1))
        clock.advance(by: .seconds(10))
        await slowGate.open()  // the running tool is allowed to finish
        let result = try await run.value

        let checkpoint = try #require(result.outcome?.checkpoint)
        let assistant = try #require(checkpoint.messages.first { $0.role == .assistant })
        #expect(assistant.toolCalls.map(\.name) == ["first", "second"])
        #expect(checkpoint.messages.compactMap(\.toolResult).map(\.name) == ["first", "second"])
        #expect(third.calls.isEmpty)
    }

    @Test("time spent waiting for a confirmation does not count toward the deadline")
    func confirmationTimeDoesNotCount() async throws {
        let clock = FakeClock()
        let gate = Gate()
        let write = FakeTool(name: "write_it", effect: .write)
        let presenter = RecordingConfirmationPresenter { await gate.wait() }
        let provider = MockProvider(responses: [.toolCall(name: "write_it", arguments: .object([:])), .text("Done.")])
        let turn = TurnRequest(messages: [.user("go")], deadline: .seconds(10))
        let orchestrator = orchestrator(provider, tools: [write], clock: clock, presenter: presenter)

        let run = Task { try await orchestrator.run(turn).collectAll() }
        #expect(await eventually { presenter.requests.count == 1 }, "The user is being asked")
        clock.advance(by: .seconds(120))  // the user takes two minutes
        await gate.open()
        let result = try await run.value

        #expect(result.outcome?.isCompleted == true, "The turn did not run out of time")
        #expect(write.calls.count == 1)
        #expect(result.text == "Done.")
    }

    @Test("time spent in a permission prompt does not count toward the deadline")
    func permissionPromptTimeDoesNotCount() async throws {
        let clock = FakeClock()
        let gate = Gate()
        let prompting = FakeTool(name: "needs_permission") { _, _ in
            // What a permissions broker does while the system prompt is up.
            await TurnTimeBudget.paused { await gate.wait() }
            return ToolOutput(forModel: .string("granted"))
        }
        let provider = MockProvider(responses: [
            .toolCall(name: "needs_permission", arguments: .object([:])), .text("Done."),
        ])
        let turn = TurnRequest(messages: [.user("go")], deadline: .seconds(10))
        let orchestrator = orchestrator(provider, tools: [prompting], clock: clock)

        let run = Task { try await orchestrator.run(turn).collectAll() }
        #expect(await eventually { prompting.calls.count == 1 })
        clock.advance(by: .seconds(120))
        await gate.open()
        let result = try await run.value

        #expect(result.outcome?.isCompleted == true)
    }

    @Test("a turn without a deadline never hands off")
    func noDeadlineNoHandoff() async throws {
        let provider = MockProvider(responses: [.text("Fine.")])
        let result = try await orchestrator(provider).run(TurnRequest(messages: [.user("go")])).collectAll()
        #expect(result.outcome?.isCompleted == true)
    }
}

/// Holds callers until the test opens it.
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}
