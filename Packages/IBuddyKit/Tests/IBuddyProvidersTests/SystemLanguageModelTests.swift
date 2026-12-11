#if canImport(FoundationModels)
    import FoundationModels
    import Foundation
    import IBuddyCore
    import IBuddyTestSupport
    import Testing

    @testable import IBuddyProviders

    /// True when this machine has a usable system model.
    ///
    /// The live tests skip themselves otherwise.
    ///
    /// The Simulator reports the model as available when its Mac has it, but it has no model assets of its own,
    /// so generating there fails. The live tests need a Mac or a device.
    private let systemModelIsAvailable: Bool = {
        #if targetEnvironment(simulator)
            return false
        #else
            if case .available = SystemLanguageModel.default.availability { return true }
            return false
        #endif
    }()

    @Suite("Schema translation")
    struct SchemaTranslationTests {
        @Test("an object schema with every kind of property becomes a generation schema")
        func translatesEveryKind() {
            let definition = ToolDefinition(
                name: "create_reminder", description: "Creates a reminder.",
                parameters: .object(
                    properties: [
                        "title": .string(description: "What to remember"),
                        "priority": .string(description: nil, allowedValues: ["low", "high"]),
                        "count": .integer(description: nil),
                        "amount": .number(description: nil),
                        "done": .boolean(description: nil),
                        "tags": .array(items: .string(), description: "Labels"),
                    ], required: ["title"], description: "Arguments"))
            #expect(SchemaTranslator.generationSchema(for: definition) != nil)
        }

        @Test("a tool with no parameters still translates")
        func translatesEmptyObject() {
            let definition = ToolDefinition(
                name: "ping", description: "Pings.", parameters: .object(properties: [:]))
            #expect(SchemaTranslator.generationSchema(for: definition) != nil)
        }
    }

    @Suite("Apple on-device model (live)", .serialized)
    struct SystemLanguageModelLiveTests {
        private func provider() -> AppleFoundationModelProvider {
            AppleFoundationModelProvider(
                factory: SystemLanguageModelFactory(), availabilitySource: SystemLanguageModelAvailability())
        }

        @Test(
            .spec("providers/on-device-provider-answers-without-network"),
            .enabled(if: systemModelIsAvailable, "Needs a device with Apple Intelligence available"))
        func answersWithoutNetwork() async throws {
            // No network is needed by construction: the provider has no HTTP client at all.
            var text = ""
            for try await event in provider().stream(
                ChatRequest(turnID: UUID(), messages: [.user("Reply with one short sentence about the sea.")]))
            {
                if case .text(let fragment) = event { text += fragment }
            }
            #expect(!text.isEmpty)
        }

        @Test(
            .spec("providers/on-device-provider-calls-an-offered-tool"),
            .enabled(if: systemModelIsAvailable, "Needs a device with Apple Intelligence available"))
        func callsAnOfferedTool() async throws {
            let request = ChatRequest(
                turnID: UUID(),
                messages: [
                    .system("Always use the get_weather tool to answer weather questions."),
                    .user("What is the weather in Lisbon right now?"),
                ], tools: [LLMProviderContract.weatherTool])
            let provider = provider()
            var calls: [ToolCall] = []
            for try await event in provider.stream(request) {
                if case .toolCall(let call) = event { calls.append(call) }
            }
            await provider.finishTurn(request.turnID)
            #expect(calls.first?.name == "get_weather")
        }

        @Test(
            "the real model resumes with the tool result and answers from it (D3 round trip)",
            .enabled(if: systemModelIsAvailable, "Needs a device with Apple Intelligence available"))
        func resumesWithToolResult() async throws {
            let turn = UUID()
            let tools = [LLMProviderContract.weatherTool]
            let messages: [ChatMessage] = [
                .system("Always use the get_weather tool to answer weather questions."),
                .user("What is the weather in Lisbon right now? Include the temperature in your answer."),
            ]
            let provider = provider()
            var calls: [ToolCall] = []
            for try await event in provider.stream(ChatRequest(turnID: turn, messages: messages, tools: tools)) {
                if case .toolCall(let call) = event { calls.append(call) }
            }
            let call = try #require(calls.first)

            var answer = ""
            let followUp = ChatRequest(
                turnID: turn,
                messages: messages + [
                    .assistant("", toolCalls: [call]),
                    .tool(ToolResultPayload(callID: call.id, name: call.name, content: "23 degrees and sunny")),
                ], tools: tools)
            for try await event in provider.stream(followUp) {
                if case .text(let fragment) = event { answer += fragment }
            }
            await provider.finishTurn(turn)
            #expect(answer.contains("23"), "The answer should use the tool result. Got: \(answer)")
        }
    }
#endif
