internal import Foundation
public import IBuddyCore
internal import Testing

/// Which behavior a contract check is about to exercise.
///
/// A provider backed by a script (the mock) uses it to set up the right response. A real provider
/// ignores it and answers the prompt the check sends.
public enum ContractScenario: Sendable, Hashable {
    /// A plain-text answer.
    case text
    /// The model decides to call the offered tool.
    case toolCall
    /// The model continues after a tool result.
    case toolResult
    /// A request larger than the context window.
    case oversizedRequest
    /// A response that takes a while, so it can be cancelled mid-stream.
    case slowStream
    /// A plain-text answer to a message that carries an image.
    case image
}

/// The behavior every ``LLMProvider`` must have, as reusable checks.
///
/// Run it from a test with a factory that returns the provider for each scenario:
///
/// ```swift
/// @Test(.spec("providers/text-response-streams-in-fragments"))
/// func textStreams() async { await LLMProviderContract.textResponseStreamsInFragments(makeProvider) }
/// ```
///
/// ``verify(_:)`` runs them all.
public enum LLMProviderContract {
    /// Returns the provider to test for a scenario.
    public typealias Factory = @Sendable (ContractScenario) -> any LLMProvider

    /// The tool the contract offers the model.
    public static let weatherTool = ToolDefinition(
        name: "get_weather",
        description: "Gets the current weather for a city.",
        parameters: .object(
            properties: ["city": .string(description: "The city name")], required: ["city"]))

    /// Runs every check.
    public static func verify(_ makeProvider: Factory) async {
        await textResponseStreamsInFragments(makeProvider)
        await toolCallIsEmittedAsAStructuredRequest(makeProvider)
        await toolResultsContinueTheConversation(makeProvider)
        await contextWindowIsReported(makeProvider)
        await contextExceedsTheModelWindow(makeProvider)
        await requestIsCancelledMidStream(makeProvider)
        await imageIsReadFromTheRequestAlone(makeProvider)
    }

    /// Checks the scenario `providers/text-response-streams-in-fragments`.
    public static func textResponseStreamsInFragments(_ makeProvider: Factory) async {
        let provider = makeProvider(.text)
        let request = ChatRequest(turnID: UUID(), messages: [.user("Say hello in one short sentence.")])
        do {
            let events = try await collect(provider.stream(request))
            let fragments = events.compactMap { event -> String? in
                if case .text(let text) = event { return text }
                return nil
            }
            #expect(!fragments.isEmpty, "A text response has at least one text fragment")
            #expect(!fragments.joined().isEmpty, "The fragments make up a non-empty answer")
            expectWellFormed(events, from: provider)
        } catch {
            Issue.record("The text response failed: \(error)")
        }
    }

    /// Checks the scenario `providers/tool-call-is-emitted-as-a-structured-request`.
    public static func toolCallIsEmittedAsAStructuredRequest(_ makeProvider: Factory) async {
        let provider = makeProvider(.toolCall)
        let request = ChatRequest(
            turnID: UUID(), messages: [.user("What's the weather in Lisbon right now?")], tools: [weatherTool])
        do {
            let events = try await collect(provider.stream(request))
            let calls = events.compactMap { event -> ToolCall? in
                if case .toolCall(let call) = event { return call }
                return nil
            }
            #expect(!calls.isEmpty, "The model asks for the offered tool")
            for call in calls {
                #expect(call.name == weatherTool.name, "The call names an offered tool")
                #expect(!call.id.isEmpty, "The call has an identifier")
                do {
                    try weatherTool.parameters.validate(call.arguments)
                } catch {
                    Issue.record("The arguments don't conform to the tool's schema: \(error)")
                }
            }
            expectWellFormed(events, from: provider)
        } catch {
            Issue.record("The tool-call response failed: \(error)")
        }
    }

    /// Checks the scenario `providers/tool-results-continue-the-conversation`.
    public static func toolResultsContinueTheConversation(_ makeProvider: Factory) async {
        let provider = makeProvider(.toolResult)
        let call = ToolCall(id: "call-1", name: weatherTool.name, arguments: .object(["city": .string("Lisbon")]))
        let result = ToolResultPayload(callID: call.id, name: call.name, content: #"{"temperature_c":21}"#)
        let request = ChatRequest(
            turnID: UUID(),
            messages: [
                .user("What's the weather in Lisbon right now?"), .assistant("", toolCalls: [call]), .tool(result),
            ],
            tools: [weatherTool])
        do {
            let events = try await collect(provider.stream(request))
            let text = events.compactMap { event -> String? in
                if case .text(let text) = event { return text }
                return nil
            }.joined()
            #expect(!text.isEmpty, "The provider answers using the tool result")
            expectWellFormed(events, from: provider)
        } catch {
            Issue.record("Continuing after a tool result failed: \(error)")
        }
    }

    /// Checks the scenario `providers/context-window-is-reported`.
    public static func contextWindowIsReported(_ makeProvider: Factory) async {
        let provider = makeProvider(.text)
        let capabilities = provider.capabilities
        #expect(capabilities.contextWindowTokens > 0, "The provider reports its context window in tokens")
        #expect(capabilities.maxTools > 0, "The provider reports how many tools it can be offered")
        #expect(
            provider.capabilities(forModel: nil).contextWindowTokens > 0,
            "The window of the model a conversation names is positive too")
    }

    /// A provider that says it reads images answers a message whose image comes in the request's bytes alone.
    ///
    /// There is no file behind the image. A provider that doesn't read images is skipped.
    public static func imageIsReadFromTheRequestAlone(_ makeProvider: Factory) async {
        let provider = makeProvider(.image)
        guard provider.capabilities.supportsVision else { return }
        let image = ImageInput(filename: "Photo 1", mediaType: "image/png", data: Data([0x89, 0x50, 0x4E, 0x47]))
        let message = ChatMessage(
            role: .user, content: "What is in this photo?", parts: [.text("What is in this photo?"), .image(image)])
        do {
            let events = try await collect(provider.stream(ChatRequest(turnID: UUID(), messages: [message])))
            expectWellFormed(events)
            #expect(events.contains { if case .text = $0 { true } else { false } }, "The image is answered")
        } catch {
            Issue.record("A provider that reads images failed on an image in the request: \(error)")
        }
    }

    /// A provider with a model list refuses a model that isn't on it, before anything streams.
    ///
    /// - Parameters:
    ///   - provider: A provider whose list doesn't hold `unknownModel`.
    ///   - unknownModel: A model the list doesn't hold.
    public static func unknownModelIsRefused(_ provider: any LLMProvider, unknownModel: String) async {
        var events: [ChatEvent] = []
        do {
            let request = ChatRequest(turnID: UUID(), messages: [.user("Hello")], modelID: unknownModel)
            for try await event in provider.stream(request) { events.append(event) }
            Issue.record("A model the list doesn't hold must be refused")
        } catch let error as ProviderError {
            #expect(error == .unavailable(.modelNotOffered), "The error is `modelNotOffered`, not \(error)")
        } catch {
            Issue.record("The provider failed with an untyped error: \(error)")
        }
        #expect(events.isEmpty, "Nothing streams before the refusal")
    }

    /// Checks the scenario `providers/context-exceeds-the-model-window`.
    public static func contextExceedsTheModelWindow(_ makeProvider: Factory) async {
        let provider = makeProvider(.oversizedRequest)
        let words = provider.capabilities.contextWindowTokens * 4
        let request = ChatRequest(
            turnID: UUID(), messages: [.user(String(repeating: "word ", count: words))])
        do {
            _ = try await collect(provider.stream(request))
            Issue.record("A request larger than the context window must fail")
        } catch let error as ProviderError {
            #expect(error == .contextTooLong, "The error is `contextTooLong`, not \(error)")
            #expect(!error.userMessage.isEmpty, "The error carries a message the user can read")
        } catch {
            Issue.record("The provider failed with an untyped error: \(error)")
        }
    }

    /// Checks the scenario `providers/request-is-cancelled-mid-stream`.
    public static func requestIsCancelledMidStream(_ makeProvider: Factory) async {
        let provider = makeProvider(.slowStream)
        let request = ChatRequest(
            turnID: UUID(), messages: [.user("Write a long story about a lighthouse keeper.")])
        let stream = provider.stream(request)

        let consumer = Task { () -> (eventsAfterCancel: Int, error: (any Error)?) in
            var seen = 0
            var afterCancel = 0
            do {
                for try await _ in stream {
                    seen += 1
                    if seen == 1 { withUnsafeCurrentTask { $0?.cancel() } } else { afterCancel += 1 }
                }
                return (afterCancel, nil)
            } catch {
                return (afterCancel, error)
            }
        }
        let finished = await finishes(consumer, within: .seconds(5))
        guard let outcome = finished else {
            consumer.cancel()
            Issue.record("The stream didn't end promptly after the consumer cancelled")
            return
        }
        #expect(outcome.eventsAfterCancel <= 1, "No further events follow a cancellation")
        if let error = outcome.error {
            let isCancellation = error is CancellationError || (error as? ProviderError) == .cancelled
            #expect(isCancellation, "A stream that fails after cancellation fails with `cancelled`, not \(error)")
        }
    }

    // MARK: - Helpers

    /// Checks the rules every response from `provider` follows: one `finished`, last, and no web search
    /// events unless the provider declares web search.
    public static func expectWellFormed(_ events: [ChatEvent], from provider: any LLMProvider) {
        expectWellFormed(events)
        guard !provider.capabilities.supportsWebSearch else { return }
        let searchEvents = events.filter {
            switch $0 {
            case .webSearch, .citation: true
            default: false
            }
        }
        #expect(searchEvents.isEmpty, "A provider without web search reports no search or citation")
    }

    /// Checks the ordering rules every response follows: one `finished`, and it comes last.
    public static func expectWellFormed(_ events: [ChatEvent]) {
        let finishedCount = events.filter { if case .finished = $0 { true } else { false } }.count
        #expect(finishedCount == 1, "A response has exactly one finished event, but has \(finishedCount)")
        if case .finished = events.last {
        } else {
            Issue.record("The last event is the finished event")
        }
    }

    private static func collect(_ stream: AsyncThrowingStream<ChatEvent, any Error>) async throws -> [ChatEvent] {
        var events: [ChatEvent] = []
        for try await event in stream { events.append(event) }
        return events
    }

    private static func finishes<Value: Sendable>(
        _ task: Task<Value, Never>, within limit: Duration
    ) async -> Value? {
        await withTaskGroup(of: Value?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
