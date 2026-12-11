import Foundation
import IBuddyCore
import Testing

@testable import IBuddyProviders

@Suite("MockProvider")
struct MockProviderTests {
    private func collect(_ provider: MockProvider, _ request: ChatRequest) async throws -> [ChatEvent] {
        var events: [ChatEvent] = []
        for try await event in provider.stream(request) { events.append(event) }
        return events
    }

    private func request(_ text: String = "hi", tools: [ToolDefinition] = []) -> ChatRequest {
        ChatRequest(turnID: UUID(), messages: [.user(text)], tools: tools)
    }

    @Test("plays queued responses in order, then a default answer")
    func queueOrder() async throws {
        let provider = MockProvider(responses: [.text("one"), .text("two")])
        #expect(try await collect(provider, request()).first == .text("one"))
        #expect(try await collect(provider, request()).first == .text("two"))
        #expect(try await collect(provider, request()).first == .text("This is a mock answer."))
    }

    @Test("several tool calls in one response get distinct call ids")
    func severalToolCalls() async throws {
        let provider = MockProvider()
        provider.enqueue(
            .toolCalls([("a", .object([:])), ("b", .object(["x": .number(1)]))]))
        let events = try await collect(provider, request())
        let calls = events.compactMap { event -> ToolCall? in
            if case .toolCall(let call) = event { return call }
            return nil
        }
        #expect(calls.map(\.name) == ["a", "b"])
        #expect(Set(calls.map(\.id)).count == 2)
        #expect(events.count == 3)
    }

    @Test("a failure step ends the stream with that error and no finished event")
    func failureStep() async {
        let provider = MockProvider(responses: [.text("partial").followed(by: .failure(.network))])
        var seen: [ChatEvent] = []
        do {
            for try await event in provider.stream(request()) { seen.append(event) }
            Issue.record("Expected the stream to fail")
        } catch {
            #expect((error as? ProviderError) == .network)
        }
        #expect(seen == [.text("partial")])
    }

    @Test("an unavailable provider refuses requests with the reason")
    func unavailable() async {
        let provider = MockProvider(availability: .unavailable(.turnedOffByUser))
        #expect(await provider.availability() == .unavailable(.turnedOffByUser))
        await #expect(throws: ProviderError.unavailable(.turnedOffByUser)) { try await collect(provider, request()) }
        provider.setAvailability(.available)
        #expect(await provider.availability().isAvailable)
    }

    @Test("a request larger than the window fails, counting tool definitions")
    func windowIncludesTools() async {
        let provider = MockProvider(capabilities: .mock(contextWindowTokens: 100))
        let bigTool = ToolDefinition(
            name: "t", description: String(repeating: "d", count: 600), parameters: .object(properties: [:]))
        await #expect(throws: ProviderError.contextTooLong) { try await collect(provider, request(tools: [bigTool])) }
    }

    @Test("records requests and the turns it was told are finished")
    func recordsRequestsAndFinishedTurns() async throws {
        let provider = MockProvider()
        let sent = request()
        _ = try await collect(provider, sent)
        await provider.finishTurn(sent.turnID)
        #expect(provider.requests == [sent])
        #expect(provider.finishedTurns == [sent.turnID])
    }

    @Test("usage comes from the response or is estimated from the request")
    func usage() async throws {
        let provider = MockProvider(responses: [MockResponse(steps: [.text("x")], usage: Usage(inputTokens: 7))])
        #expect(try await collect(provider, request()).last == .finished(Usage(inputTokens: 7)))
        guard case .finished(let estimated) = try await collect(provider, request("hello")).last else {
            Issue.record("No finished event")
            return
        }
        #expect((estimated?.inputTokens ?? 0) > 0)
    }

    @Test("capabilities can describe a cloud model")
    func cloudCapabilities() {
        let capabilities = ProviderCapabilities.mock(isOnDevice: false, supportsToolCalling: false)
        #expect(!capabilities.isOnDevice && !capabilities.supportsToolCalling)
    }
}
