import Foundation
import IBuddyCore
import IBuddyTestSupport

@testable import IBuddyProviders

/// What a stream produced: the events it delivered, and the error it ended with, if any.
struct StreamOutcome {
    var events: [ChatEvent] = []
    var error: (any Error)?

    var text: String { events.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined() }
    var calls: [ToolCall] { events.compactMap { if case .toolCall(let call) = $0 { call } else { nil } } }
    var providerError: ProviderError? { error as? ProviderError }
    var finishedCount: Int { events.filter { if case .finished = $0 { true } else { false } }.count }
    var usage: Usage? {
        for event in events { if case .finished(let usage) = event { return usage } }
        return nil
    }
}

func run(_ provider: any LLMProvider, _ request: ChatRequest) async -> StreamOutcome {
    var outcome = StreamOutcome()
    do {
        for try await event in provider.stream(request) { outcome.events.append(event) }
    } catch {
        outcome.error = error
    }
    return outcome
}

let reminderTool = ToolDefinition(
    name: "create_reminder", description: "Create a reminder for the user.",
    parameters: .object(
        properties: ["title": .string(), "due": .string(description: "ISO 8601 date and time")], required: ["title"]))

func userRequest(_ text: String = "Remind me to buy milk tomorrow at 9.") -> ChatRequest {
    ChatRequest(turnID: UUID(), messages: [.user(text)], tools: [reminderTool])
}

func reply(stream name: String, status: Int = 200) throws -> ScriptedHTTPClient.Reply {
    .init(status: status, lines: try ChatGPTFixtures.lines(name))
}

func reply(error name: String) throws -> ScriptedHTTPClient.Reply {
    let fixture = try ChatGPTFixtures.error(name)
    return .init(status: fixture.status, lines: fixture.lines)
}

func makeProvider(
    _ client: ScriptedHTTPClient, tokens: FakeAccessTokenSource = FakeAccessTokenSource(),
    model: String? = "gpt-6-luna", contextWindow: Int? = 272_000,
    modelRejected: @escaping @Sendable (String) async -> Void = { _ in }
) -> ChatGPTProvider {
    ChatGPTProvider(
        http: client, tokens: tokens, model: { model }, contextWindow: { _ in contextWindow },
        modelRejected: modelRejected)
}
