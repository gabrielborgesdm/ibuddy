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
    /// The Simulator uses its host Mac's model. That only works when the Simulator's iOS version matches the
    /// Mac's OS version. Otherwise the model reports itself available but generating fails with
    /// `ModelManagerError 1026`, and the live tests fail.
    private let systemModelIsAvailable: Bool = SystemLanguageModel.default.isAvailable

    @Suite("System model errors")
    struct SystemModelErrorTests {
        @Test(.spec("providers/a-context-error-from-the-system-model"))
        func contextErrorBecomesContextTooLong() {
            let error = LanguageModelError.contextSizeExceeded(
                .init(contextSize: 8_192, tokenCount: 40_062, debugDescription: "private prompt text"))
            #expect(SystemModelErrors.map(error) as? ProviderError == .contextTooLong)
        }

        @Test(.spec("providers/the-system-model-declines-a-request"))
        func guardrailAndRefusalBecomeDeclined() {
            let guardrail = LanguageModelError.guardrailViolation(.init(debugDescription: "private prompt text"))
            #expect(SystemModelErrors.map(guardrail) as? ProviderError == .declined)
            let refusal = LanguageModelError.refusal(.init(explanation: "no", debugDescription: "private"))
            #expect(SystemModelErrors.map(refusal) as? ProviderError == .declined)
        }

        @Test("the other iOS 27 errors keep their retry behavior")
        func otherErrors() {
            #expect(
                SystemModelErrors.map(LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "")))
                    as? ProviderError == .rateLimited)
            #expect(
                SystemModelErrors.map(LanguageModelError.timeout(.init(debugDescription: ""))) as? ProviderError
                    == .network)
            #expect(SystemModelErrors.map(CancellationError()) is CancellationError)
            #expect(SystemModelErrors.map(CocoaError(.fileNoSuchFile)) as? ProviderError == .unknown)
        }
    }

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

    @Suite("Transcript translation")
    struct TranscriptTranslationTests {
        @Test("each entry keeps its role, in order, and tool calls keep their arguments")
        func keepsRolesAndOrder() throws {
            let call = ToolCall(id: "call-1", name: "get_weather", arguments: .object(["city": .string("Lisbon")]))
            let transcript = OnDeviceTranscript(
                instructions: "Be brief.",
                entries: [
                    .prompt("weather?"), .toolCalls([call]),
                    .toolOutput(callID: "call-1", name: "get_weather", content: "21 degrees"),
                    .response("It is 21."),
                ])

            let result = TranscriptTranslator.translate(transcript, tools: [])

            #expect(result.count == 5)
            let entries = Array(result)
            guard case .instructions(let instructions) = entries[0] else {
                Issue.record("not instructions")
                return
            }
            guard case .prompt(let prompt) = entries[1] else {
                Issue.record("not a prompt")
                return
            }
            guard case .toolCalls(let calls) = entries[2] else {
                Issue.record("not tool calls")
                return
            }
            guard case .toolOutput(let output) = entries[3] else {
                Issue.record("not tool output")
                return
            }
            guard case .response(let response) = entries[4] else {
                Issue.record("not a response")
                return
            }
            #expect(text(of: instructions.segments) == "Be brief.")
            #expect(text(of: prompt.segments) == "weather?")
            #expect(calls.first?.toolName == "get_weather" && calls.first?.id == "call-1")
            #expect(calls.first?.arguments.jsonString.contains("Lisbon") == true)
            #expect(output.id == "call-1" && text(of: output.segments) == "21 degrees")
            #expect(text(of: response.segments) == "It is 21.")
        }

        @Test("with no instructions and no tools, the conversation has no instructions entry")
        func noInstructionsEntry() {
            let result = TranscriptTranslator.translate(
                OnDeviceTranscript(instructions: "", entries: [.prompt("hi")]), tools: [])
            #expect(result.count == 1)
        }

        private func text(of segments: [Transcript.Segment]) -> String {
            segments.compactMap { if case .text(let text) = $0 { text.content } else { nil } }.joined()
        }
    }

    #if targetEnvironment(simulator)
        @Suite("Apple on-device model in the Simulator")
        struct SimulatorAvailabilityTests {
            @Test(.spec("providers/simulator-uses-the-model-of-its-host-mac"))
            func simulatorUsesTheModelOfItsHostMac() async {
                let expected: OnDeviceAvailability =
                    switch SystemLanguageModel.default.availability {
                    case .available: .available
                    case .unavailable(.deviceNotEligible): .deviceNotEligible
                    case .unavailable(.appleIntelligenceNotEnabled): .appleIntelligenceNotEnabled
                    case .unavailable: .modelNotReady
                    }
                #expect(await SystemLanguageModelAvailability().current() == expected)
            }
        }
    #endif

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
            "the real model accepts a conversation with earlier turns and a tool round trip",
            .enabled(if: systemModelIsAvailable, "Needs a device with Apple Intelligence available"))
        func answersFromAStructuredHistory() async throws {
            let call = ToolCall(id: "call-1", name: "get_weather", arguments: .object(["city": .string("Lisbon")]))
            let request = ChatRequest(
                turnID: UUID(),
                messages: [
                    .system("You are IBuddy. Answer in one short sentence."),
                    .user("Hi"), .assistant("Hello! How can I help you?"),
                    .user("Weather in Lisbon?"), .assistant("", toolCalls: [call]),
                    .tool(ToolResultPayload(callID: "call-1", name: "get_weather", content: "21 degrees")),
                    .assistant("It is 21 degrees."),
                    .user("Which city did I ask about?"),
                ], tools: [LLMProviderContract.weatherTool])
            var answer = ""
            let provider = provider()
            for try await event in provider.stream(request) {
                if case .text(let fragment) = event { answer += fragment }
            }
            await provider.finishTurn(request.turnID)
            #expect(answer.contains("Lisbon"), "Got: \(answer)")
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
