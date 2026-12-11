import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

@Suite("Orchestrator loop")
struct OrchestratorTests {
    private let lisbon: JSONValue = .object(["city": .string("Lisbon")])
    private let citySchema: JSONSchema = .object(properties: ["city": .string()], required: ["city"])

    private func orchestrator(
        _ provider: MockProvider, tools: [any AssistantTool],
        presenter: any ConfirmationPresenter = RecordingConfirmationPresenter()
    ) -> Orchestrator {
        makeOrchestrator(catalog: makeCatalog(tools), provider: provider, confirmations: presenter)
    }

    private func request(_ text: String = "go", stepLimit: Int = 8) -> TurnRequest {
        TurnRequest(messages: [.user(text)], stepLimit: stepLimit)
    }

    private func lastToolResults(_ provider: MockProvider) -> [ToolResultPayload] {
        provider.requests.last.map(toolResults(in:)) ?? []
    }

    // MARK: Tool loop

    @Test(.spec("agent/single-tool-call-then-answer"))
    func singleToolCallThenAnswer() async throws {
        let weather = FakeTool(name: "get_weather", parameters: citySchema) { _, _ in
            ToolOutput(forModel: .object(["temperature": .number(21)]))
        }
        let provider = MockProvider(responses: [
            .toolCall(name: "get_weather", arguments: lisbon), .text("It is ", "21 degrees."),
        ])
        let turn = request("weather in Lisbon?")

        let events = try await orchestrator(provider, tools: [weather]).run(turn).collectAll()

        #expect(weather.calls == [lisbon], "The tool runs exactly once with the requested arguments")
        #expect(events.text == "It is 21 degrees.")
        #expect(events.outcome?.isCompleted == true)
        let second = try #require(provider.requests.last)
        #expect(provider.requests.count == 2)
        #expect(toolResults(in: second).count == 1)
        #expect(toolResults(in: second).first?.content.contains("21") == true)
        #expect(second.messages.contains { $0.role == .assistant && $0.toolCalls.count == 1 })
        #expect(provider.finishedTurns == [turn.turnID], "The provider is told the turn is over")
    }

    @Test(.spec("agent/multiple-steps-in-one-turn"))
    func multipleStepsInOneTurn() async throws {
        let order = OrderLog()
        let first = FakeTool(name: "first") { _, _ in
            order.add("first")
            return ToolOutput(forModel: .string("one"))
        }
        let second = FakeTool(name: "second") { _, _ in
            order.add("second")
            return ToolOutput(forModel: .string("two"))
        }
        let provider = MockProvider(responses: [
            .toolCall(name: "first", arguments: .object([:])),
            .toolCall(name: "second", arguments: .object([:])),
            .text("Both done."),
        ])

        let events = try await orchestrator(provider, tools: [first, second]).run(request()).collectAll()

        #expect(order.values == ["first", "second"])
        #expect(events.text == "Both done.")
        #expect(events.outcome?.isCompleted == true)
        #expect(provider.requests.count == 3)
    }

    @Test(.spec("agent/several-tool-calls-in-one-response"))
    func severalToolCallsInOneResponse() async throws {
        let order = OrderLog()
        let read = FakeTool(name: "read_it") { _, _ in
            order.add("read")
            return ToolOutput(forModel: .string("read result"))
        }
        let write = FakeTool(name: "write_it", effect: .write, summary: "Write the thing") { _, _ in
            order.add("write")
            return ToolOutput(forModel: .string("write result"))
        }
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)]) {
            order.add("asked")
        }
        let provider = MockProvider(responses: [
            .toolCalls([("read_it", .object([:])), ("write_it", .object([:]))]), .text("Done."),
        ])

        let events = try await orchestrator(provider, tools: [read, write], presenter: presenter).run(request())
            .collectAll()

        #expect(order.values == ["read", "asked", "write"], "Read runs, then the user is asked, then write runs")
        #expect(presenter.requests.map(\.summary) == ["Write the thing"])
        #expect(events.confirmations.count == 1)
        let followUp = try #require(provider.requests.last)
        #expect(
            toolResults(in: followUp).map(\.content).count == 2,
            "The model receives both results before it continues")
        #expect(provider.requests.count == 2, "All results go back in one follow-up request")
        #expect(events.text == "Done.")
    }

    @Test("a declined write in a multi-call response only affects that call")
    func declinedWriteOnlyAffectsItsCall() async throws {
        let read = FakeTool(name: "read_it") { _, _ in ToolOutput(forModel: .string("read result")) }
        let write = FakeTool(name: "write_it", effect: .write)
        let provider = MockProvider(responses: [
            .toolCalls([("write_it", .object([:])), ("read_it", .object([:]))]), .text("Okay."),
        ])
        let presenter = RecordingConfirmationPresenter(answers: [.deny])

        let events = try await orchestrator(provider, tools: [read, write], presenter: presenter).run(request())
            .collectAll()

        #expect(write.calls.isEmpty)
        #expect(read.calls.count == 1, "The next call still runs")
        let results = lastToolResults(provider)
        #expect(results.count == 2)
        #expect(results[0].isError)
        #expect(!results[1].isError)
        #expect(events.outcome?.isCompleted == true)
    }

    @Test(.spec("agent/unknown-tool-requested"))
    func unknownToolRequested() async throws {
        let real = FakeTool(name: "real_tool")
        let provider = MockProvider(responses: [
            .toolCall(name: "made_up_tool", arguments: .object([:])), .text("Sorry, carrying on."),
        ])

        let events = try await orchestrator(provider, tools: [real]).run(request()).collectAll()

        #expect(real.calls.isEmpty, "No tool runs")
        let result = try #require(lastToolResults(provider).first)
        #expect(result.isError)
        #expect(result.content.contains("made_up_tool"), "The error names the unknown tool")
        #expect(events.text == "Sorry, carrying on.", "The model may continue")
        #expect(events.toolRuns.first?.toolID == nil)
    }

    @Test(.spec("agent/tool-fails"))
    func toolFails() async throws {
        struct Boom: LocalizedError { var errorDescription: String? { "the disk is full" } }
        let broken = FakeTool(name: "broken") { _, _ in throw Boom() }
        let provider = MockProvider(responses: [
            .toolCall(name: "broken", arguments: .object([:])), .text("That did not work."),
        ])

        let events = try await orchestrator(provider, tools: [broken]).run(request()).collectAll()

        let result = try #require(lastToolResults(provider).first)
        #expect(result.isError)
        #expect(result.content.contains("the disk is full"), "The model receives a description of the failure")
        #expect(events.text == "That did not work.")
        #expect(events.outcome?.isCompleted == true, "The turn continues")
    }

    @Test(.spec("agent/invalid-tool-arguments"))
    func invalidToolArguments() async throws {
        let weather = FakeTool(name: "get_weather", parameters: citySchema)
        let provider = MockProvider(responses: [
            .toolCall(name: "get_weather", arguments: .object(["city": .number(7)])), .text("Let me retry."),
        ])

        let events = try await orchestrator(provider, tools: [weather]).run(request()).collectAll()

        #expect(weather.calls.isEmpty, "The tool does not run")
        let result = try #require(lastToolResults(provider).first)
        #expect(result.isError)
        #expect(result.content.contains("city"), "The error describes the mismatch")
        #expect(events.outcome?.isCompleted == true)
    }

    @Test("a tool that returns an error output is reported to the model as an error")
    func errorOutputIsAnError() async throws {
        let tool = FakeTool(name: "denied") { _, _ in .error("Reminders access is off.", actions: [.openSettings]) }
        let provider = MockProvider(responses: [.toolCall(name: "denied", arguments: .object([:])), .text("ok")])

        let events = try await orchestrator(provider, tools: [tool]).run(request()).collectAll()

        let run = try #require(events.toolRuns.first)
        #expect(run.result.isError)
        #expect(run.actions == [.openSettings])
    }

    // MARK: Step limit

    @Test(.spec("agent/step-limit-reached"))
    func stepLimitReached() async throws {
        let looping = FakeTool(name: "again")
        let provider = MockProvider(responses: [
            .text("Working. ").followed(by: .toolCall(name: "again", arguments: .object([:]))),
            .toolCall(name: "again", arguments: .object([:])),
            .toolCall(name: "again", arguments: .object([:])),
            .toolCall(name: "again", arguments: .object([:])),
        ])

        let events = try await orchestrator(provider, tools: [looping]).run(request(stepLimit: 2)).collectAll()

        #expect(looping.calls.count == 2, "Further tools don't run")
        #expect(events.outcome?.isStepLimit == true, "The caller gets a step-limit notice")
        #expect(events.text == "Working. ", "The partial answer is returned")
        #expect(provider.requests.count == 3)
        #expect(provider.finishedTurns.count == 1)
    }

    @Test("failed, invalid and unknown calls all count as steps")
    func everyRequestedCallCounts() async throws {
        let weather = FakeTool(name: "get_weather", parameters: citySchema)
        let provider = MockProvider(responses: [
            .toolCall(name: "nope", arguments: .object([:])),
            .toolCall(name: "get_weather", arguments: .object([:])),
            .toolCall(name: "get_weather", arguments: lisbon),
        ])

        let events = try await orchestrator(provider, tools: [weather]).run(request(stepLimit: 2)).collectAll()

        #expect(events.outcome?.isStepLimit == true)
        #expect(weather.calls.isEmpty)
    }

    @Test("a provider failure ends the turn with that error and still finishes the turn")
    func providerFailure() async throws {
        let provider = MockProvider(responses: [.failure(.network)])
        let turn = request()
        await #expect(throws: ProviderError.network) {
            try await orchestrator(provider, tools: []).run(turn).collectAll()
        }
        #expect(provider.finishedTurns == [turn.turnID])
    }

    @Test(.spec("providers/tools-are-not-sent-to-a-provider-without-tool-support"))
    func toolsAreNotSentToAProviderWithoutToolSupport() async throws {
        let provider = MockProvider(
            capabilities: .mock(supportsToolCalling: false),
            responses: [.text("I can't use tools, but here's an answer.")])
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([FakeTool(name: "lookup")]), provider: provider,
            confirmations: RecordingConfirmationPresenter())

        let events = try await orchestrator.run(TurnRequest(messages: [.user("look something up")])).collectAll()

        #expect(provider.requests.count == 1)
        #expect(provider.requests.first?.tools.isEmpty == true, "No tool definitions are sent")
        #expect(events.outcome?.isCompleted == true)
    }
}

/// Records the order things happened in.
final class OrderLog: Sendable {
    private let storage = Mutex<[String]>([])
    func add(_ value: String) { storage.withLock { $0.append(value) } }
    var values: [String] { storage.withLock { $0 } }
}

extension AsyncThrowingStream where Element == TurnEvent {
    /// Reads the stream to its end.
    func collectAll() async throws -> [TurnEvent] {
        var events: [TurnEvent] = []
        for try await event in self { events.append(event) }
        return events
    }
}
