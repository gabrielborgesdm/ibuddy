import Testing

@testable import IBuddyTestSupport

@Suite("LLMProviderContract checks itself")
struct LLMProviderContractTests {
    @Test("a correct provider passes every check")
    func correctProviderPasses() async {
        await LLMProviderContract.verify { _ in ReferenceProvider() }
    }

    @Test(
        "a provider that breaks one rule fails the check for that rule",
        arguments: [
            ReferenceProvider.Flaw.noFinishedEvent, .twoFinishedEvents, .textAfterFinished,
        ])
    func streamOrderingFlaws(flaw: ReferenceProvider.Flaw) async {
        await withKnownIssue {
            await LLMProviderContract.textResponseStreamsInFragments { _ in ReferenceProvider(flaw) }
        }
    }

    @Test("a provider that never calls the offered tool fails the tool-call check")
    func noToolCall() async {
        await withKnownIssue {
            await LLMProviderContract.toolCallIsEmittedAsAStructuredRequest { _ in
                ReferenceProvider(.answersWithTextInsteadOfCallingTheTool)
            }
        }
    }

    @Test("a tool call whose arguments break the schema fails the tool-call check")
    func invalidArguments() async {
        await withKnownIssue {
            await LLMProviderContract.toolCallIsEmittedAsAStructuredRequest { _ in
                ReferenceProvider(.toolArgumentsViolateSchema)
            }
        }
    }

    @Test("a provider that goes silent after a tool result fails the continuation check")
    func silentAfterToolResult() async {
        await withKnownIssue {
            await LLMProviderContract.toolResultsContinueTheConversation { _ in
                ReferenceProvider(.noAnswerAfterToolResult)
            }
        }
    }

    @Test("a provider that cites a page without declaring web search fails the check")
    func citesWithoutDeclaringWebSearch() async {
        await withKnownIssue {
            await LLMProviderContract.textResponseStreamsInFragments { _ in
                ReferenceProvider(.citesWithoutDeclaringWebSearch)
            }
        }
    }

    @Test("a provider with no context window fails the capabilities check")
    func noContextWindow() async {
        await withKnownIssue {
            await LLMProviderContract.contextWindowIsReported { _ in ReferenceProvider(.zeroContextWindow) }
        }
    }

    @Test(
        "a provider that accepts or mis-reports an oversized request fails the check",
        arguments: [
            ReferenceProvider.Flaw.acceptsOversizedRequests, .failsOversizedRequestsWithAnUntypedError,
            .failsOversizedRequestsWithTheWrongCase,
        ])
    func oversizedFlaws(flaw: ReferenceProvider.Flaw) async {
        await withKnownIssue {
            await LLMProviderContract.contextExceedsTheModelWindow { _ in ReferenceProvider(flaw) }
        }
    }

    @Test("a correct provider ends its stream promptly when the consumer cancels")
    func cancellation() async {
        await LLMProviderContract.requestIsCancelledMidStream { _ in ReferenceProvider() }
    }
}
