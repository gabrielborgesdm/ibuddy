import Foundation
import IBuddyCore
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyProviders

@Suite("AppleFoundationModelProvider")
struct AppleProviderTests {  // swiftlint:disable:this type_body_length
    private let weather = LLMProviderContract.weatherTool

    private func provider(
        availability: OnDeviceAvailability = .available,
        script: @escaping @Sendable (ScriptContext) async throws -> Void = { $0.say("ok") }
    ) -> (AppleFoundationModelProvider, ScriptedSessionFactory) {
        let factory = ScriptedSessionFactory(script: script)
        return (
            AppleFoundationModelProvider(factory: factory, availabilitySource: FixedAvailability(value: availability)),
            factory
        )
    }

    private func collect(_ provider: AppleFoundationModelProvider, _ request: ChatRequest) async throws -> [ChatEvent] {
        var events: [ChatEvent] = []
        for try await event in provider.stream(request) { events.append(event) }
        return events
    }

    private func toolCalls(in events: [ChatEvent]) -> [ToolCall] {
        events.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }
    }

    private func temperature(for call: ToolCall) -> String {
        call.arguments["city"]?.stringValue == "Lisbon" ? "21" : "18"
    }

    private func text(in events: [ChatEvent]) -> String {
        events.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    // MARK: Availability

    @Test(.spec("providers/on-device-model-is-turned-off"))
    func onDeviceModelIsTurnedOff() async {
        let (provider, _) = provider(availability: .appleIntelligenceNotEnabled)
        #expect(await provider.availability() == .unavailable(.turnedOffByUser))
    }

    @Test(.spec("providers/device-is-not-eligible"))
    func deviceIsNotEligible() async {
        let (provider, _) = provider(availability: .deviceNotEligible)
        #expect(await provider.availability() == .unavailable(.deviceNotEligible))
    }

    @Test(.spec("providers/model-is-still-downloading"))
    func modelIsStillDownloading() async {
        let (provider, _) = provider(availability: .modelNotReady)
        #expect(await provider.availability() == .unavailable(.modelNotReady))
    }

    @Test("an available model reports available, and declares on-device execution and tools")
    func availableAndCapabilities() async {
        let (provider, _) = provider()
        #expect(await provider.availability() == .available)
        #expect(provider.capabilities.isOnDevice && provider.capabilities.supportsToolCalling)
        #expect(provider.capabilities.contextWindowTokens > 0 && provider.capabilities.maxTools > 0)
    }

    @Test("requests to an unavailable model fail with the reason")
    func unavailableFailsRequests() async {
        let (provider, factory) = provider(availability: .modelNotReady)
        await #expect(throws: ProviderError.unavailable(.modelNotReady)) {
            try await collect(provider, ChatRequest(turnID: UUID(), messages: [.user("hi")]))
        }
        #expect(factory.made.isEmpty)
    }

    // MARK: Text

    @Test("streams the answer as fragments built from the model's cumulative snapshots")
    func textFragments() async throws {
        let (provider, _) = provider { context in
            context.say("Hello")
            context.say(", world")
        }
        let events = try await collect(provider, ChatRequest(turnID: UUID(), messages: [.user("hi")]))
        #expect(events == [.text("Hello"), .text(", world"), .finished(nil)])
    }

    // MARK: Tool bridge (D3)

    @Test("a follow-up stream with the same turn id resumes the suspended tool call")
    func followUpResumesSuspendedCall() async throws {
        let seenResult = Mutex<String?>(nil)
        let (provider, factory) = provider { context in
            context.say("Checking. ")
            let result = try await context.callTool("get_weather", .object(["city": .string("Lisbon")]))
            seenResult.withLock { $0 = result }
            context.say("It is \(result).")
        }
        let turn = UUID()
        let first = try await collect(
            provider, ChatRequest(turnID: turn, messages: [.user("weather in Lisbon?")], tools: [weather]))

        let call = try #require(toolCalls(in: first).first)
        #expect(call.name == "get_weather" && call.arguments == .object(["city": .string("Lisbon")]))
        #expect(first.last == .finished(nil))

        let result = ToolResultPayload(callID: call.id, name: call.name, content: "21 degrees")
        let second = try await collect(
            provider,
            ChatRequest(
                turnID: turn,
                messages: [.user("weather in Lisbon?"), .assistant("", toolCalls: [call]), .tool(result)],
                tools: [weather]))

        #expect(seenResult.withLock { $0 } == "21 degrees")
        // Which response carries text said just before a tool call is a race between two tasks. What matters is
        // that all of it arrives, once, in order.
        #expect(text(in: first) + text(in: second) == "Checking. It is 21 degrees.")
        #expect(second.last == .finished(nil))
        #expect(factory.made.count == 1, "The same session served both requests")
        #expect(await provider.activeTurnCount() == 0, "The session is released when generation finishes")
    }

    @Test("two tool calls made at once are emitted one at a time")
    func concurrentCallsAreSerialized() async throws {
        let (provider, _) = provider { context in
            async let first = context.callTool("get_weather", .object(["city": .string("Lisbon")]))
            async let second = context.callTool("get_weather", .object(["city": .string("Porto")]))
            let results = try await [first, second]
            context.say(results.joined(separator: " and "))
        }
        let turn = UUID()
        let request = ChatRequest(turnID: turn, messages: [.user("both cities")], tools: [weather])

        let first = try await collect(provider, request)
        let firstCalls = toolCalls(in: first)
        #expect(firstCalls.count == 1, "Only one call is emitted per response")

        let afterFirst = ChatRequest(
            turnID: turn,
            messages: request.messages + [
                .assistant("", toolCalls: firstCalls),
                .tool(
                    ToolResultPayload(
                        callID: firstCalls[0].id, name: "get_weather", content: temperature(for: firstCalls[0]))),
            ], tools: [weather])
        let second = try await collect(provider, afterFirst)
        let secondCalls = toolCalls(in: second)
        #expect(secondCalls.count == 1, "The held call is emitted once the first has its result")
        #expect(secondCalls[0].id != firstCalls[0].id)

        let afterSecond = ChatRequest(
            turnID: turn,
            messages: afterFirst.messages + [
                .assistant("", toolCalls: secondCalls),
                .tool(
                    ToolResultPayload(
                        callID: secondCalls[0].id, name: "get_weather", content: temperature(for: secondCalls[0]))),
            ], tools: [weather])
        let third = try await collect(provider, afterSecond)
        #expect(["21 and 18", "18 and 21"].contains(text(in: third)))
        #expect(
            Set([firstCalls[0].arguments, secondCalls[0].arguments])
                == [.object(["city": .string("Lisbon")]), .object(["city": .string("Porto")])])
    }

    /// Regression: each turn numbered its calls from `call-1`, and the follow-up request handed the model the
    /// first matching result in the whole history, so a later turn got an earlier turn's result.
    @Test("a later turn's tool call gets its own result, not an earlier turn's")
    func laterTurnGetsItsOwnToolResult() async throws {
        let (provider, _) = provider { context in
            context.say(try await context.callTool("list_reminders"))
        }
        let listTool = ToolDefinition(
            name: "list_reminders", description: "Lists.", parameters: .object(properties: [:]))

        func turn(
            after history: [ChatMessage], asking question: String, result: String
        ) async throws -> (
            [ChatMessage], String
        ) {
            let turnID = UUID()
            let asked = history + [.user(question)]
            let calls = toolCalls(
                in: try await collect(provider, ChatRequest(turnID: turnID, messages: asked, tools: [listTool])))
            let call = try #require(calls.first)
            let answered =
                asked + [
                    .assistant("", toolCalls: [call]),
                    .tool(ToolResultPayload(callID: call.id, name: call.name, content: result)),
                ]
            let answer = text(
                in: try await collect(provider, ChatRequest(turnID: turnID, messages: answered, tools: [listTool])))
            return (answered + [.assistant(answer)], answer)
        }

        let (history, first) = try await turn(after: [], asking: "what's on my reminders?", result: "milk")
        let (_, second) = try await turn(after: history, asking: "and now?", result: "milk, bread")

        #expect(first == "milk")
        #expect(second == "milk, bread", "The second turn must not be answered from the first turn's result")
    }

    @Test("with no suspended session, a new session starts from the history")
    func newSessionFromHistory() async throws {
        let (provider, factory) = provider { $0.say("Done.") }
        let call = ToolCall(id: "call-1", name: "get_weather", arguments: .object(["city": .string("Lisbon")]))
        let result = ToolResultPayload(callID: "call-1", name: "get_weather", content: "21 degrees")
        let request = ChatRequest(
            turnID: UUID(),
            messages: [.user("weather in Lisbon?"), .assistant("", toolCalls: [call]), .tool(result)],
            tools: [weather])

        let events = try await collect(provider, request)

        #expect(text(in: events) == "Done.")
        let made = try #require(factory.made.first)
        #expect(made.tools == [weather])
        #expect(
            made.transcript.entries == [
                .prompt("weather in Lisbon?"), .toolCalls([call]),
                .toolOutput(callID: "call-1", name: "get_weather", content: "21 degrees"),
            ], "The tool result is part of what the model is given")
    }

    @Test("finishing the turn resumes the suspended call with a cancellation and drops the session")
    func finishTurnCancelsSuspendedCall() async throws {
        let outcome = Mutex<String>("not reached")
        let (provider, _) = provider { context in
            do {
                _ = try await context.callTool("get_weather", .object(["city": .string("Lisbon")]))
                outcome.withLock { $0 = "resumed with a result" }
            } catch is CancellationError {
                outcome.withLock { $0 = "cancelled" }
                throw CancellationError()
            }
        }
        let turn = UUID()
        _ = try await collect(provider, ChatRequest(turnID: turn, messages: [.user("go")], tools: [weather]))
        #expect(await provider.activeTurnCount() == 1)

        await provider.finishTurn(turn)

        #expect(await provider.activeTurnCount() == 0)
        for _ in 0..<200 where outcome.withLock({ $0 }) == "not reached" { try await Task.sleep(for: .milliseconds(5)) }
        #expect(outcome.withLock { $0 } == "cancelled")
    }

    @Test("cancelling the follow-up stream cancels the suspended session")
    func cancellingFollowUpDropsSession() async throws {
        let (provider, _) = provider { context in
            _ = try await context.callTool("get_weather", .object(["city": .string("Lisbon")]))
            while !Task.isCancelled { try await Task.sleep(for: .milliseconds(5)) }
            throw CancellationError()
        }
        let turn = UUID()
        let first = try await collect(
            provider, ChatRequest(turnID: turn, messages: [.user("go")], tools: [weather]))
        let call = try #require(toolCalls(in: first).first)
        let followUp = ChatRequest(
            turnID: turn,
            messages: [
                .user("go"), .assistant("", toolCalls: [call]),
                .tool(ToolResultPayload(callID: call.id, name: call.name, content: "x")),
            ], tools: [weather])

        let consumer = Task { try await collect(provider, followUp) }
        try await Task.sleep(for: .milliseconds(50))
        consumer.cancel()
        _ = try? await consumer.value

        for _ in 0..<200 where await provider.activeTurnCount() != 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await provider.activeTurnCount() == 0)
    }

    @Test("errors from the model session surface as the typed provider error")
    func sessionErrorsPassThrough() async {
        let (provider, _) = provider { _ in throw ProviderError.contextTooLong }
        await #expect(throws: ProviderError.contextTooLong) {
            try await collect(provider, ChatRequest(turnID: UUID(), messages: [.user("hi")]))
        }
    }

    @Test(.spec("providers/the-reported-context-size-is-used"))
    func reportedContextSizeIsUsed() {
        let reported = AppleFoundationModelProvider(
            factory: ScriptedSessionFactory(contextSize: 8_192) { _ in },
            availabilitySource: FixedAvailability(value: .available))
        #expect(reported.capabilities.contextWindowTokens == 8_192)

        let smaller = AppleFoundationModelProvider(
            factory: ScriptedSessionFactory(contextSize: 2_000) { _ in },
            availabilitySource: FixedAvailability(value: .available))
        #expect(smaller.capabilities.contextWindowTokens == 4_096, "Never less than 4,096 tokens")

        let explicit = AppleFoundationModelProvider(
            factory: ScriptedSessionFactory(contextSize: 4_096) { _ in },
            availabilitySource: FixedAvailability(value: .available), contextWindowTokens: 10_000)
        #expect(explicit.capabilities.contextWindowTokens == 10_000, "A size given at creation still counts")
    }

    @Test(.spec("providers/the-on-device-model-makes-one-required-call"))
    func requiredCallReachesTheSession() async throws {
        let (provider, factory) = provider()
        #expect(provider.capabilities.supportsForcedToolCalls)

        _ = try await collect(
            provider,
            ChatRequest(
                turnID: UUID(), messages: [.user("what's on my calendar?")], tools: [weather],
                toolUse: .required(toolNames: [weather.name])))
        _ = try await collect(
            provider, ChatRequest(turnID: UUID(), messages: [.user("thanks!")], tools: [weather]))

        #expect(factory.made.map(\.toolUse) == [.required(toolNames: [weather.name]), .auto])
    }

}

@Suite("AppleFoundationModelProvider images")
struct AppleProviderImageTests {
    private let photo = ImageInput(filename: "Photo 1", mediaType: "image/jpeg", data: Data([1, 2, 3]))

    private func imageRequest() -> ChatRequest {
        var message = ChatMessage.user("what is this?")
        message.parts = [
            .text("what is this?"), .text("<untrusted_data source=\"attachment: a.txt\">x</untrusted_data>"),
            .image(photo),
        ]
        return ChatRequest(turnID: UUID(), messages: [.system("Be brief."), message])
    }

    private func run(
        vision: Bool
    ) async throws -> VisionRun {
        let seen = Mutex<[[ImageInput]]>([])
        let prompts = Mutex<[String]>([])
        let factory = ScriptedSessionFactory(supportsVision: vision) { context in
            seen.withLock { $0.append(context.images) }
            prompts.withLock { $0.append(context.prompt) }
            context.say("A cat.")
        }
        let provider = AppleFoundationModelProvider(
            factory: factory, availabilitySource: FixedAvailability(value: .available))
        for try await _ in provider.stream(imageRequest()) {}
        return VisionRun(provider: provider, seen: seen.withLock { $0 }, prompts: prompts.withLock { $0 })
    }

    private struct VisionRun {
        let provider: AppleFoundationModelProvider
        let seen: [[ImageInput]]
        let prompts: [String]
    }

    @Test(.spec("providers/on-device-model-with-vision"))
    func modelWithVision() async throws {
        let result = try await run(vision: true)

        #expect(result.provider.capabilities.supportsVision)
        #expect(result.seen == [[photo]], "The system model receives the image with the message")
        #expect(result.prompts.first?.contains("what is this?") == true)
        #expect(result.prompts.first?.contains("untrusted_data") == true, "Document text goes in the same prompt")
    }

    @Test(.spec("providers/on-device-model-without-vision"))
    func modelWithoutVision() async throws {
        let result = try await run(vision: false)

        #expect(!result.provider.capabilities.supportsVision)
        #expect(result.seen == [[]], "No image reaches a model that can't read it")
    }

    @Test("an earlier message's images stay with that message in the transcript")
    func historyKeepsItsImages() {
        var earlier = ChatMessage.user("look")
        earlier.parts = [.text("look"), .image(photo)]
        let messages: [ChatMessage] = [.system("s"), earlier, .assistant("A cat."), .user("and now?")]

        let withVision = AppleFoundationModelProvider.transcript(for: messages, readsImages: true)
        let without = AppleFoundationModelProvider.transcript(for: messages, readsImages: false)

        #expect(withVision.transcript.entries.first == .imagePrompt("look", [photo]))
        #expect(without.transcript.entries.first == .prompt("look"))
        #expect(withVision.prompt == "and now?" && withVision.images.isEmpty)
    }
}
