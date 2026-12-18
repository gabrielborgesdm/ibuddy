import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyProviders

@Suite("ChatGPT stream parsing")
struct ChatGPTStreamTests {
    @Test(.spec("providers/chatgpt-text-streams"))
    func textStreams() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])

        let outcome = await run(makeProvider(client), userRequest())

        #expect(outcome.error == nil)
        let fragments = outcome.events.compactMap { event -> String? in
            if case .text(let text) = event { text } else { nil }
        }
        #expect(fragments.count > 1, "The answer arrives in several fragments")
        #expect(outcome.text.hasPrefix("Reminder set"))
        #expect(outcome.finishedCount == 1, "One finished event")
        if case .finished = outcome.events.last {} else { Issue.record("The finished event is last") }
        #expect(outcome.usage == Usage(inputTokens: 140, outputTokens: 17), "The usage OpenAI reported")
    }

    @Test(.spec("providers/chatgpt-function-call-is-assembled"))
    func functionCallIsAssembled() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "fragmented-arguments")])

        let outcome = await run(makeProvider(client), userRequest())

        #expect(outcome.calls.count == 1, "Several argument fragments make one call")
        let call = try #require(outcome.calls.first)
        #expect(call.id == "call_1")
        #expect(call.name == "create_reminder")
        #expect(call.arguments == .object(["title": .string("Buy milk"), "due": .string("2026-11-15T09:00:00")]))
        #expect(outcome.finishedCount == 1)

        let recorded = await run(
            makeProvider(ScriptedHTTPClient(replies: [try reply(stream: "two-calls-turn1")])), userRequest())
        #expect(recorded.calls.first?.name == "create_reminder", "A real recorded stream gives its call too")
        #expect(recorded.calls.first?.arguments["title"] == .string("Buy milk"))
    }

    @Test(.spec("providers/malformed-function-arguments"))
    func malformedFunctionArguments() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "malformed-arguments")])

        let outcome = await run(makeProvider(client), userRequest())

        #expect(outcome.providerError == .unknown)
        #expect(outcome.calls.isEmpty, "No call is emitted for it")
        #expect(outcome.finishedCount == 0)
    }

    @Test(.spec("providers/several-function-calls-in-one-answer"))
    func severalFunctionCalls() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "two-calls-turn1")])

        let outcome = await run(makeProvider(client), userRequest("Two reminders"))

        #expect(outcome.calls.count == 2)
        #expect(
            outcome.calls.map { $0.arguments["title"] } == [.string("Buy milk"), .string("Call mom")],
            "In OpenAI's order")
        #expect(Set(outcome.calls.map(\.id)).count == 2, "Each call keeps its own identifier")
        #expect(outcome.finishedCount == 1)
    }

    @Test(.spec("providers/plan-limit-reached-mid-answer"))
    func planLimitReachedMidAnswer() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "text-then-usage-limit")])

        let outcome = await run(makeProvider(client), userRequest())

        #expect(outcome.text == "Sure, let me check", "The streamed text stays")
        #expect(outcome.providerError == .unavailable(.usageLimitReached))
        #expect(outcome.finishedCount == 0, "No finished event")
    }

    @Test("events the parser doesn't know are ignored, including a reasoning item and response.metadata")
    func unknownEventsAreIgnored() async throws {
        let lines = [
            "event: response.metadata", #"data: {"type":"response.metadata","metadata":{"x":1}}"#, "",
            "event: response.brand_new_event", #"data: {"type":"response.brand_new_event","anything":[1,2]}"#, "",
            "event: response.output_item.done",
            #"data: {"type":"response.output_item.done","item":{"type":"reasoning","id":"rs_1","encrypted_content":"x"}}"#,
            "",
            "event: response.output_text.delta", #"data: {"type":"response.output_text.delta","delta":"Hi"}"#, "",
            "event: response.completed",
            #"data: {"type":"response.completed","response":{"usage":{"input_tokens":1,"output_tokens":2}}}"#, "",
        ]
        let client = ScriptedHTTPClient(replies: [.init(lines: lines)])

        let outcome = await run(makeProvider(client), userRequest())

        #expect(outcome.error == nil)
        #expect(outcome.text == "Hi")
        #expect(outcome.finishedCount == 1)
    }

    @Test("an incomplete answer that isn't a limit, and a stream that ends early, are errors")
    func incompleteAndTruncated() async throws {
        let incomplete = [
            "event: response.incomplete",
            #"data: {"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}"#,
            "",
        ]
        let first = await run(makeProvider(ScriptedHTTPClient(replies: [.init(lines: incomplete)])), userRequest())
        #expect(first.providerError == .unknown)

        let truncated = [
            "event: response.output_text.delta", #"data: {"type":"response.output_text.delta","delta":"Hi"}"#, "",
        ]
        let second = await run(makeProvider(ScriptedHTTPClient(replies: [.init(lines: truncated)])), userRequest())
        #expect(second.text == "Hi")
        #expect(second.providerError == .network, "A stream that stops before it completes is a dropped connection")
    }
}

@Suite("ChatGPT error mapping")
struct ChatGPTErrorTests {
    private func outcome(
        _ errorFixture: String, tokens: FakeAccessTokenSource = FakeAccessTokenSource(),
        rejected: @escaping @Sendable (String) async -> Void = { _ in }
    ) async throws -> (StreamOutcome, ScriptedHTTPClient) {
        let client = ScriptedHTTPClient(replies: [try reply(error: errorFixture)])
        let result = await run(makeProvider(client, tokens: tokens, modelRejected: rejected), userRequest())
        return (result, client)
    }

    @Test(.spec("providers/plan-limit-reached-before-the-answer"))
    func planLimitBeforeTheAnswer() async throws {
        let (result, _) = try await outcome("usage-limit")

        #expect(result.providerError == .unavailable(.usageLimitReached))
        #expect(result.events.isEmpty, "Nothing was emitted before the failure")
        #expect(
            ChatGPTErrorMapping.action(
                for: ChatGPTAPIError(status: 429, code: "subscription_sharing_usage_limit_exceeded"))
                == .fail(.unavailable(.usageLimitReached)))
    }

    @Test(.spec("providers/session-rejected-by-openai"))
    func sessionRejectedMapping() async throws {
        for code in ["subscription_sharing_invalid_user", "token_revoked", "anything"] {
            #expect(
                ChatGPTErrorMapping.action(for: ChatGPTAPIError(status: 401, code: code)) == .renewAndRetry, "\(code)")
        }
        #expect(
            ChatGPTErrorMapping.action(for: ChatGPTAPIError(status: 403, code: "chatpass_v2_scope_not_authorized"))
                == .endSession(.signedOut, then: .unavailable(.signedOut)))
        let tokens = FakeAccessTokenSource()
        let (result, _) = try await outcome("chatpass-scope", tokens: tokens)
        #expect(result.providerError == .unavailable(.signedOut))
        #expect(await tokens.endedSessions == [.signedOut])
    }

    @Test(.spec("providers/openai-is-unavailable"))
    func openAIIsUnavailable() async throws {
        for fixture in ["usage-unavailable", "bad-gateway"] {
            let (result, _) = try await outcome(fixture)
            #expect(result.providerError == .unavailable(.serviceUnavailable), "\(fixture)")
        }
        for status in [500, 502, 503, 504] {
            #expect(
                ChatGPTErrorMapping.action(for: ChatGPTAPIError(status: status, code: nil))
                    == .fail(.unavailable(.serviceUnavailable)))
        }
        #expect(
            ChatGPTErrorMapping.action(for: ChatGPTAPIError(status: 503, code: "subscription_sharing_user_unavailable"))
                == .fail(.unavailable(.serviceUnavailable)))
    }

    @Test(.spec("providers/chatgpt-rate-limits-a-request"))
    func rateLimitedMapping() async throws {
        let (result, client) = try await outcome("rate-limited")

        #expect(result.providerError == .rateLimited)
        #expect(client.requests.count == 1, "No retry")
    }

    @Test(.spec("providers/chatgpt-says-the-context-is-too-long"))
    func contextTooLong() async throws {
        let (result, _) = try await outcome("context-too-long")

        #expect(result.providerError == .contextTooLong)
    }

    @Test(.spec("providers/chatgpt-while-offline"))
    func whileOffline() async throws {
        let client = ScriptedHTTPClient(replies: [.init(failure: URLError(.notConnectedToInternet))])

        let result = await run(makeProvider(client), userRequest())

        #expect(result.providerError == .network)
        #expect(result.events.isEmpty, "Before any event")
        let timedOut = await run(
            makeProvider(ScriptedHTTPClient(replies: [.init(failure: URLError(.timedOut))])), userRequest())
        #expect(timedOut.providerError == .network)
    }

    @Test("a plan that isn't eligible ends the session, and an unknown model asks for the list again")
    func notEligibleAndUnknownModel() async throws {
        let tokens = FakeAccessTokenSource()
        let (notEligible, _) = try await outcome("not-eligible", tokens: tokens)
        #expect(notEligible.providerError == .unavailable(.planNotEligible))
        #expect(await tokens.endedSessions == [.planNotEligible])

        let rejected = RejectedModels()
        let (unknown, _) = try await outcome("unknown-model") { await rejected.add($0) }
        #expect(unknown.providerError == .unavailable(.modelNotOffered))
        #expect(await rejected.slugs == ["gpt-6-luna"])
    }

    @Test("other failures are unknown, and a mid-stream error maps the same way as a status")
    func otherFailures() async throws {
        let (result, _) = try await outcome("unsupported-capability")
        #expect(result.providerError == .unknown)
        #expect(
            ChatGPTErrorMapping.action(
                for: ChatGPTAPIError(status: nil, code: "subscription_sharing_user_not_eligible"))
                == .endSession(.planNotEligible, then: .unavailable(.planNotEligible)))
        #expect(ChatGPTErrorMapping.providerError(for: CancellationError()) == .cancelled)
        #expect(ChatGPTErrorMapping.providerError(for: URLError(.cancelled)) == .cancelled)
        #expect(ChatGPTErrorMapping.code(inBody: "<html>") == nil)
    }

    @Test("no failure's message contains the token")
    func tokenIsNotInMessages() async throws {
        for fixture in [
            "usage-limit", "invalid-user", "token-revoked", "not-eligible", "usage-unavailable", "rate-limited",
        ] {
            let tokens = FakeAccessTokenSource(token: "secret-token-1", renewal: .success("secret-token-2"))
            let (result, _) = try await outcome(fixture, tokens: tokens)
            let message = result.providerError?.userMessage ?? ""
            #expect(!message.contains("secret-token"), "\(fixture)")
            #expect(!"\(String(describing: result.error))".contains("secret-token"), "\(fixture)")
        }
    }
}

private actor RejectedModels {
    private(set) var slugs: [String] = []
    func add(_ slug: String) { slugs.append(slug) }
}
