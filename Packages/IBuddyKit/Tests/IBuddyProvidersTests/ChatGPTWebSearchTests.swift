import Foundation
import IBuddyCore
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyProviders

extension StreamOutcome {
    var searches: [WebSearchActivity] {
        events.compactMap { if case .webSearch(let activity) = $0 { activity } else { nil } }
    }

    var citations: [WebCitation] {
        events.compactMap { if case .citation(let citation) = $0 { citation } else { nil } }
    }

    /// Each event's kind, in order, with runs of text fragments folded into one `text`.
    var shape: [String] {
        events.reduce(into: []) { shape, event in
            let kind =
                switch event {
                case .text: "text"
                case .webSearch(.started): "searchStarted"
                case .webSearch(.finished): "searchFinished"
                case .citation: "citation"
                case .toolCall: "toolCall"
                case .finished: "finished"
                default: "other"
                }
            if kind != "text" || shape.last != "text" { shape.append(kind) }
        }
    }
}

private func searchRequest(tools: [ToolDefinition] = [reminderTool]) -> ChatRequest {
    ChatRequest(turnID: UUID(), messages: [.user("What's the latest iOS version?")], tools: tools, webSearch: true)
}

private func body(of request: URLRequest) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: try #require(request.httpBody))
}

private func offersSearch(_ request: URLRequest) throws -> Bool {
    try body(of: request)["tools"]?.arrayValue?.contains { $0["type"]?.stringValue == "web_search" } ?? false
}

/// The slugs a provider reported refused, and whether it may search, like the account keeps them.
private final class SearchRefusals: Sendable {
    private let refused = Mutex<[String]>([])
    var slugs: [String] { refused.withLock { $0 } }
    func allows(_ slug: String) -> Bool { !refused.withLock { $0.contains(slug) } }
    func refuse(_ slug: String) { refused.withLock { $0.append(slug) } }
}

private func makeSearchingProvider(_ client: ScriptedHTTPClient, refusals: SearchRefusals) -> ChatGPTProvider {
    ChatGPTProvider(
        http: client, tokens: FakeAccessTokenSource(), model: { "gpt-6-luna" },
        allowsWebSearch: { refusals.allows($0) }, webSearchRefused: { refusals.refuse($0) })
}

@Suite("ChatGPT web search request")
struct ChatGPTWebSearchRequestTests {
    private func body(_ request: ChatRequest) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: ResponsesMapping.body(for: request, model: "gpt-6-luna"))
    }

    @Test(.spec("providers/request-offers-web-search-with-the-function-tools"))
    func offersSearchWithTheFunctions() throws {
        let json = try body(searchRequest())

        let tools = try #require(json["tools"]?.arrayValue)
        #expect(
            tools.map { $0["type"]?.stringValue } == ["function", "web_search"], "Search comes after the functions")
        #expect(tools.first?["name"]?.stringValue == "create_reminder")
        #expect(tools.last == .object(["type": .string("web_search")]), "The tool carries no options")
        for forced in ["tool_choice", "include", "max_tool_calls"] {
            #expect(json[forced] == nil, "\(forced) is not sent, so the model decides")
        }
    }

    @Test(.spec("providers/request-without-function-tools-still-offers-web-search"))
    func offersSearchAlone() throws {
        let json = try body(searchRequest(tools: []))

        #expect(json["tools"] == .array([.object(["type": .string("web_search")])]))
        #expect(json["tool_choice"] == nil)
    }

    @Test("a request that doesn't ask for search offers only its functions, and a resend can leave search out")
    func searchOnlyWhenAsked() throws {
        let plain = try body(userRequest())
        #expect(plain["tools"]?.arrayValue?.map { $0["type"]?.stringValue } == ["function"])

        let resent = try JSONDecoder().decode(
            JSONValue.self,
            from: ResponsesMapping.body(for: searchRequest(), model: "gpt-6-luna", withoutWebSearch: true))
        #expect(resent["tools"]?.arrayValue?.map { $0["type"]?.stringValue } == ["function"])
        let alone = try JSONDecoder().decode(
            JSONValue.self,
            from: ResponsesMapping.body(for: searchRequest(tools: []), model: "gpt-6-luna", withoutWebSearch: true))
        #expect(alone["tools"] == nil, "No tools at all means no tools field")
    }
}

@Suite("ChatGPT web search stream")
struct ChatGPTWebSearchStreamTests {
    private func outcome(_ fixture: String) async throws -> StreamOutcome {
        await run(makeProvider(ScriptedHTTPClient(replies: [try reply(stream: fixture)])), searchRequest())
    }

    @Test(.spec("providers/search-is-reported-before-the-answer"))
    func searchBeforeTheAnswer() async throws {
        let outcome = try await outcome("web-search-cited")

        #expect(outcome.error == nil)
        #expect(outcome.shape == ["searchStarted", "searchFinished", "text", "citation", "finished"])
        #expect(outcome.finishedCount == 1)
        #expect(outcome.text.hasPrefix("The latest released version is **iOS 27.3**."))
    }

    @Test(.spec("providers/search-query-is-passed-on-when-openai-gives-it"))
    func queryIsPassedOn() async throws {
        let outcome = try await outcome("web-search-cited")

        #expect(
            outcome.searches.last
                == .finished(query: "site:apple.com/newsroom latest iOS version released iOS December 2026"))

        let opened = try await self.outcome("web-search-several")
        #expect(
            opened.searches
                == [.started, .finished(query: "iOS 27.3 release notes"), .started, .finished(query: nil)],
            "Opening a page reports no query")
    }

    @Test(.spec("providers/search-followed-by-a-function-call-in-one-response"))
    func searchThenCall() async throws {
        let outcome = try await outcome("web-search-then-call")

        #expect(outcome.shape == ["searchStarted", "searchFinished", "toolCall", "finished"])
        #expect(outcome.calls.count == 1)
    }

    @Test(.spec("providers/answer-without-a-search"))
    func answerWithoutSearch() async throws {
        let outcome = try await outcome("web-search-not-used")

        #expect(outcome.error == nil)
        #expect(outcome.searches.isEmpty)
        #expect(outcome.citations.isEmpty)
        #expect(!outcome.text.isEmpty)
    }

    @Test("a search that cites nothing reports no citation, and the answer still streams")
    func uncitedSearch() async throws {
        let outcome = try await outcome("web-search-uncited")

        #expect(outcome.searches == [.started, .finished(query: "weather: Lisbon, Portugal")])
        #expect(outcome.citations.isEmpty)
        #expect(outcome.finishedCount == 1)
    }

    @Test(.spec("providers/cited-pages-are-reported"))
    func citedPages() async throws {
        let outcome = try await outcome("web-search-several")

        #expect(outcome.citations.map(\.url.host) == ["www.apple.com", "support.apple.com"])
        #expect(
            outcome.citations.map(\.title) == [
                "Apple expands Siri AI to be even more helpful with 27.3 software updates - Apple",
                "About iOS 27 Updates - Apple Support",
            ])
        let written = try ChatGPTFixtures.lines("web-search-several")
            .compactMap { line -> String? in
                guard line.hasPrefix("data: "),
                    let event = try? JSONDecoder().decode(JSONValue.self, from: Data(line.dropFirst(6).utf8)),
                    event["type"]?.stringValue == "response.output_text.done"
                else { return nil }
                return event["text"]?.stringValue
            }
        #expect([outcome.text] == written, "The fragments are the answer as OpenAI wrote it, links included")
    }

    @Test("a citation is reported whether it is announced on its own or only in the finished message")
    func eitherSourceOfCitations() async throws {
        let recorded = try ChatGPTFixtures.lines("web-search-cited")
        /// The fixture without the events whose data line contains every one of `markers`.
        func without(_ markers: String...) -> [String] {
            var kept: [String] = []
            var block: [String] = []
            for line in recorded + [""] {
                guard line.isEmpty else {
                    block.append(line)
                    continue
                }
                if !block.contains(where: { line in markers.allSatisfy(line.contains) }) { kept += block + [""] }
                block = []
            }
            return kept
        }

        for lines in [
            without(#""type":"response.output_text.annotation.added""#),
            without(#""type":"response.output_item.done""#, #""type":"message""#),
        ] {
            let outcome = await run(
                makeProvider(ScriptedHTTPClient(replies: [.init(lines: lines)])), searchRequest())
            #expect(outcome.error == nil)
            #expect(outcome.citations.map(\.url.host) == ["www.apple.com"])
        }
    }

    @Test(.spec("providers/same-page-cited-twice"))
    func samePageCitedTwice() async throws {
        let outcome = try await outcome("web-search-cited-twice")

        #expect(outcome.citations.count == 1, "The same page with another fragment is the same page")
        #expect(outcome.citations.first?.url.absoluteString.hasSuffix("?utm_source=openai") == true)

        let recorded = try await self.outcome("web-search-cited")
        #expect(recorded.citations.count == 1, "A citation repeated in the finished message is reported once")
    }

    @Test(.spec("providers/citation-that-isn-t-a-web-link"))
    func citationThatIsNotOnTheWeb() async throws {
        let outcome = try await outcome("web-search-cited-twice")

        #expect(outcome.citations.allSatisfy { ["http", "https"].contains($0.url.scheme) })
        #expect(!outcome.citations.contains { $0.url.host == "files.example.com" }, "The ftp citation is dropped")
        #expect(outcome.error == nil, "It doesn't fail the answer")
    }

    @Test(.spec("providers/search-is-cancelled"))
    func searchIsCancelled() async throws {
        var held = try ChatGPTFixtures.lines("web-search-cited")
        // Hold the stream right after the search starts, the way a slow search does.
        let searching = try #require(held.firstIndex { $0.contains("web_search_call.searching") })
        held = Array(held[...(searching + 2)]) + Array(repeating: ": waiting", count: 500)
        let client = ScriptedHTTPClient(replies: [.init(lines: held, delay: .milliseconds(5))])
        let stream = makeProvider(client).stream(searchRequest())

        let consumer = Task { () -> (events: [ChatEvent], error: (any Error)?) in
            var seen: [ChatEvent] = []
            do {
                for try await event in stream {
                    seen.append(event)
                    if case .webSearch(.started) = event { withUnsafeCurrentTask { $0?.cancel() } }
                }
                return (seen, nil)
            } catch {
                return (seen, error)
            }
        }
        let result = await consumer.value

        #expect(result.events.count == 1, "Nothing follows the search starting")
        if let error = result.error {
            #expect(ChatGPTErrorMapping.providerError(for: error) == .cancelled)
        }
        for _ in 0..<100 where client.cancelledStreams == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(client.cancelledStreams == 1, "The HTTP request was cancelled")
    }
}

@Suite("ChatGPT web search refused")
struct ChatGPTWebSearchRefusedTests {
    @Test(.spec("providers/web-search-refused-for-the-account"))
    func refusedForTheAccount() async throws {
        let refusals = SearchRefusals()
        let client = ScriptedHTTPClient(replies: [
            try reply(error: "web-search-refused"), try reply(stream: "web-search-not-used"),
            try reply(stream: "web-search-not-used"),
        ])
        let provider = makeSearchingProvider(client, refusals: refusals)
        #expect(provider.capabilities.supportsWebSearch)

        let outcome = await run(provider, searchRequest())

        #expect(outcome.error == nil)
        #expect(!outcome.text.isEmpty, "The answer streams normally")
        #expect(client.requests.count == 2, "Sent once more, without search")
        #expect(try offersSearch(client.requests[0]))
        #expect(try !offersSearch(client.requests[1]))
        #expect(
            try body(of: client.requests[1])["tools"]?.arrayValue?.map { $0["type"]?.stringValue } == ["function"],
            "The functions are still offered")
        #expect(refusals.slugs == ["gpt-6-luna"])
        #expect(!provider.capabilities.supportsWebSearch, "The next request with that model doesn't offer search")
        #expect(!provider.capabilities(forModel: "gpt-6-luna").supportsWebSearch)
        #expect(provider.capabilities(forModel: "gpt-6-sol").supportsWebSearch, "Another model may still search")
    }

    @Test(.spec("providers/request-without-search-is-refused-too"))
    func refusedAgainWithoutSearch() async throws {
        let refusals = SearchRefusals()
        let client = ScriptedHTTPClient(replies: [
            try reply(error: "web-search-refused"), try reply(error: "unsupported-tool"),
            try reply(stream: "web-search-not-used"),
        ])

        let outcome = await run(makeSearchingProvider(client, refusals: refusals), searchRequest())

        #expect(outcome.providerError == .unknown, "What the second refusal maps to")
        #expect(client.requests.count == 2, "Nothing more is sent")
        #expect(outcome.events.isEmpty)

        let limited = ScriptedHTTPClient(replies: [
            try reply(error: "web-search-refused"), try reply(error: "usage-limit"),
            try reply(stream: "web-search-not-used"),
        ])
        let second = await run(makeSearchingProvider(limited, refusals: SearchRefusals()), searchRequest())
        #expect(second.providerError == .unavailable(.usageLimitReached))
        #expect(limited.requests.count == 2)
    }

    @Test(.spec("providers/other-unsupported-capability-isn-t-retried"))
    func otherRefusalIsNotRetried() async throws {
        // The same refusal of a request that didn't offer search can't be about search.
        let refusals = SearchRefusals()
        let client = ScriptedHTTPClient(replies: [
            try reply(error: "unsupported-tool"), try reply(stream: "web-search-not-used"),
        ])
        let outcome = await run(makeSearchingProvider(client, refusals: refusals), userRequest())
        #expect(outcome.providerError == .unknown)
        #expect(client.requests.count == 1)
        #expect(refusals.slugs.isEmpty, "Search isn't marked refused")

        // A refusal of something other than the tools (here `temperature`), on a request that offered search.
        let otherClient = ScriptedHTTPClient(replies: [
            try reply(error: "unsupported-capability"), try reply(stream: "web-search-not-used"),
        ])
        let otherOutcome = await run(makeSearchingProvider(otherClient, refusals: refusals), searchRequest())
        #expect(otherOutcome.providerError == .unknown)
        #expect(otherClient.requests.count == 1)
        #expect(refusals.slugs.isEmpty)
    }

    @Test("the refusal is read from its param, not from its message")
    func refusalMapping() {
        let tools = ChatGPTAPIError(status: 400, code: "subscription_sharing_unsupported_capability", param: "tools")
        #expect(ChatGPTErrorMapping.action(for: tools, offeredWebSearch: true) == .dropWebSearchAndRetry)
        #expect(ChatGPTErrorMapping.action(for: tools, offeredWebSearch: false) == .fail(.unknown))
        let noParam = ChatGPTAPIError(status: 400, code: "subscription_sharing_unsupported_capability")
        #expect(ChatGPTErrorMapping.action(for: noParam, offeredWebSearch: true) == .fail(.unknown))
    }

    @Test(
        "the refusal's param is read in each shape OpenAI sends errors in",
        arguments: [
            #"{"error":{"code":"subscription_sharing_unsupported_capability","param":"tools"}}"#,
            #"{"response":{"error":{"code":"subscription_sharing_unsupported_capability","param":"tools"}}}"#,
            #"{"code":"subscription_sharing_unsupported_capability","param":"tools"}"#,
        ])
    func refusalShapes(body: String) throws {
        let error = ChatGPTErrorMapping.error(status: 400, body: body)
        #expect(error.param == "tools")
        #expect(ChatGPTErrorMapping.action(for: error, offeredWebSearch: true) == .dropWebSearchAndRetry)
    }

    @Test("a refusal that arrives as a failed stream keeps its param")
    func refusalInTheStream() {
        var parser = ResponsesStreamParser()
        let failed = SSEEvent(
            name: "response.failed",
            data:
                #"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_unsupported_capability","param":"tools"}}}"#
        )
        #expect(
            throws: ChatGPTAPIError(status: nil, code: "subscription_sharing_unsupported_capability", param: "tools")
        ) {
            _ = try parser.consume(failed)
        }
    }
}
