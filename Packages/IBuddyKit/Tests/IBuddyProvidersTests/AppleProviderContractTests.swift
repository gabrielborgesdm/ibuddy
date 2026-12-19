import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyProviders

/// Runs the shared provider contract against `AppleFoundationModelProvider`, over a scripted session.
///
/// The real model has its own live tests, which only run on a device with Apple Intelligence. These run
/// anywhere, so the contract is checked in CI too.
@Suite("AppleFoundationModelProvider follows the LLMProvider contract")
struct AppleProviderContractTests {
    private static let factory: LLMProviderContract.Factory = { scenario in
        let script: @Sendable (ScriptContext) async throws -> Void
        switch scenario {
        case .text:
            script = { context in
                context.say("Hello")
                context.say(" there.")
            }
        case .toolCall:
            script = { context in
                _ = try await context.callTool("get_weather", .object(["city": .string("Lisbon")]))
            }
        case .toolResult:
            script = { $0.say("It's 21 degrees in Lisbon.") }
        case .oversizedRequest:
            script = { _ in throw ProviderError.contextTooLong }
        case .slowStream:
            script = { context in
                for _ in 0..<200 {
                    try await Task.sleep(for: .milliseconds(20))
                    context.say("word ")
                }
            }
        case .image:
            script = { $0.say("A cat on a sofa.") }
        }
        return AppleFoundationModelProvider(
            factory: ScriptedSessionFactory(script: script), availabilitySource: FixedAvailability(value: .available))
    }

    @Test(.spec("providers/text-response-streams-in-fragments"))
    func textResponseStreamsInFragments() async {
        await LLMProviderContract.textResponseStreamsInFragments(Self.factory)
    }

    @Test(.spec("providers/tool-call-is-emitted-as-a-structured-request"))
    func toolCallIsEmittedAsAStructuredRequest() async {
        await LLMProviderContract.toolCallIsEmittedAsAStructuredRequest(Self.factory)
    }

    @Test(.spec("providers/tool-results-continue-the-conversation"))
    func toolResultsContinueTheConversation() async {
        await LLMProviderContract.toolResultsContinueTheConversation(Self.factory)
    }

    @Test(.spec("providers/context-window-is-reported"))
    func contextWindowIsReported() async {
        await LLMProviderContract.contextWindowIsReported(Self.factory)
    }

    @Test(.spec("providers/context-exceeds-the-model-window"))
    func contextExceedsTheModelWindow() async {
        await LLMProviderContract.contextExceedsTheModelWindow(Self.factory)
    }

    @Test(.spec("providers/request-is-cancelled-mid-stream"))
    func requestIsCancelledMidStream() async {
        await LLMProviderContract.requestIsCancelledMidStream(Self.factory)
    }

    @Test(.spec("providers/on-device-provider-answers-without-network"))
    func answersWithoutNetwork() async throws {
        // The provider has no HTTP client at all, so there is nothing that could reach the network.
        let provider = Self.factory(.text)
        var text = ""
        for try await event in provider.stream(ChatRequest(turnID: UUID(), messages: [.user("Say hello.")])) {
            if case .text(let fragment) = event { text += fragment }
        }
        #expect(text == "Hello there.")
        #expect(provider.capabilities.isOnDevice)
        #expect(
            !Mirror(reflecting: provider).children.contains { $0.value is any HTTPClient },
            "The provider holds no HTTP client")
    }

    @Test(.spec("providers/on-device-provider-calls-an-offered-tool"))
    func callsAnOfferedTool() async throws {
        let provider = Self.factory(.toolCall)
        let request = ChatRequest(
            turnID: UUID(), messages: [.user("What is the weather in Lisbon?")],
            tools: [LLMProviderContract.weatherTool])
        var calls: [ToolCall] = []
        for try await event in provider.stream(request) {
            if case .toolCall(let call) = event { calls.append(call) }
        }
        #expect(calls.map(\.name) == ["get_weather"])
        #expect(calls.first?.arguments == .object(["city": .string("Lisbon")]))
    }

    @Test("if it reads images, it answers an image that comes in the request alone")
    func imageIsReadFromTheRequestAlone() async {
        await LLMProviderContract.imageIsReadFromTheRequestAlone(Self.factory)
    }
}
