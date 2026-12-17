import Foundation
import IBuddyCore
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyProviders

/// What the on-device provider gives the model from the conversation so far.
@Suite("AppleFoundationModelProvider conversation")
struct AppleProviderConversationTests {
    private func provider(
        script: @escaping @Sendable (ScriptContext) async throws -> Void = { $0.say("ok") }
    ) -> (AppleFoundationModelProvider, ScriptedSessionFactory) {
        let factory = ScriptedSessionFactory(script: script)
        return (
            AppleFoundationModelProvider(
                factory: factory, availabilitySource: FixedAvailability(value: .available)), factory
        )
    }

    private func collect(_ provider: AppleFoundationModelProvider, _ request: ChatRequest) async throws {
        for try await _ in provider.stream(request) {}
    }

    @Test(.spec("providers/on-device-provider-keeps-who-said-what"))
    func keepsWhoSaidWhat() async throws {
        let seenPrompt = Mutex<String?>(nil)
        let (provider, factory) = provider { context in
            seenPrompt.withLock { $0 = context.prompt }
            context.say("ok")
        }
        // The conversation in which the model blamed the user for its own "Como posso ser útil hoje?".
        let request = ChatRequest(
            turnID: UUID(),
            messages: [
                .system("Be brief."),
                .user("Hi"), .assistant("Hello! How can I help you?"),
                .user("Teste"), .assistant("Obrigado! Queremos ajudar. Como posso ser útil hoje?"),
                .user("Por que agradeceu?"),
            ])

        try await collect(provider, request)

        let made = try #require(factory.made.first)
        #expect(made.transcript.instructions == "Be brief.", "Only the system message is an instruction")
        #expect(
            made.transcript.entries == [
                .prompt("Hi"), .response("Hello! How can I help you?"),
                .prompt("Teste"), .response("Obrigado! Queremos ajudar. Como posso ser útil hoje?"),
            ])
        #expect(seenPrompt.withLock { $0 } == "Por que agradeceu?", "The newest user message is the prompt")
    }

    @Test(.spec("providers/tool-results-never-become-instructions"))
    func toolResultsNeverBecomeInstructions() async throws {
        let (provider, factory) = provider()
        let call = ToolCall(id: "call-1", name: "get_weather", arguments: .object(["city": .string("Lisbon")]))
        let result = ToolResultPayload(callID: "call-1", name: "get_weather", content: "21 degrees")
        let request = ChatRequest(
            turnID: UUID(),
            messages: [
                .system("Be brief."),
                .user("weather in Lisbon?"),
                // No text: this assistant message only made the call.
                .assistant("", toolCalls: [call]), .tool(result),
                .assistant("It is 21."),
                .user("and tomorrow?"),
            ], tools: [LLMProviderContract.weatherTool])

        try await collect(provider, request)

        let made = try #require(factory.made.first)
        #expect(made.transcript.instructions == "Be brief.")
        #expect(!made.transcript.instructions.contains("21 degrees"))
        #expect(
            made.transcript.entries == [
                .prompt("weather in Lisbon?"),
                .toolCalls([call]),
                .toolOutput(callID: "call-1", name: "get_weather", content: "21 degrees"),
                .response("It is 21."),
            ])
    }
}
