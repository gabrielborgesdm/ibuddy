import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyProviders

/// Runs the shared provider contract against `MockProvider`, one scripted response per scenario.
@Suite("MockProvider follows the LLMProvider contract")
struct MockProviderContractTests {
    private static let factory: LLMProviderContract.Factory = { scenario in
        let provider = MockProvider(capabilities: .mock(isOnDevice: true, contextWindowTokens: 1_000, maxTools: 6))
        switch scenario {
        case .text:
            provider.enqueue(.text("Hello", " there."))
        case .toolCall:
            provider.enqueue(
                .toolCall(name: "get_weather", arguments: .object(["city": .string("Lisbon")])))
        case .toolResult:
            provider.enqueue(.text("It's 21 degrees in Lisbon."))
        case .oversizedRequest:
            break
        case .slowStream:
            provider.enqueue(.slowText(fragments: 200, every: .milliseconds(20)))
        }
        return provider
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
}
