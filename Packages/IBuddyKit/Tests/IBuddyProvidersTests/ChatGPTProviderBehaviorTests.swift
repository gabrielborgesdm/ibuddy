import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyProviders

@Suite("ChatGPT provider")
struct ChatGPTProviderBehaviorTests {
    @Test(.spec("providers/chatgpt-is-unavailable-when-signed-out"))
    func unavailableWhenSignedOut() async {
        let client = ScriptedHTTPClient(replies: [])
        let provider = makeProvider(client, tokens: FakeAccessTokenSource(missingReason: .signedOut))

        #expect(await provider.availability() == .unavailable(.signedOut))
        let result = await run(provider, userRequest())
        #expect(result.providerError == .unavailable(.signedOut))
        #expect(client.requests.isEmpty, "OpenAI is never contacted")
    }

    @Test("availability follows the stored state, and a missing model or welcome means missing configuration")
    func availability() async {
        let client = ScriptedHTTPClient(replies: [])
        #expect(await makeProvider(client).availability() == .available)
        #expect(await makeProvider(client, model: nil).availability() == .unavailable(.missingConfiguration))
        let noPlan = FakeAccessTokenSource(missingReason: .planNotEligible)
        #expect(await makeProvider(client, tokens: noPlan).availability() == .unavailable(.planNotEligible))
        let noModel = await run(makeProvider(client, model: nil), userRequest())
        #expect(noModel.providerError == .unavailable(.missingConfiguration))
        #expect(client.requests.isEmpty)
    }

    @Test("it declares honest capabilities")
    func capabilities() {
        let client = ScriptedHTTPClient(replies: [])
        let provider = makeProvider(client, contextWindow: 272_000)
        #expect(provider.capabilities.contextWindowTokens == 272_000, "The chosen model's window")
        #expect(
            makeProvider(client, contextWindow: nil).capabilities.contextWindowTokens == 128_000, "Else a safe default")
        #expect(provider.capabilities.isOnDevice == false)
        #expect(provider.capabilities.knowledgeCutoff == nil)
        #expect(provider.capabilities.supportsToolCalling && provider.capabilities.supportsStreaming)
        #expect(provider.capabilities.supportsVision, "It reads images, as the plan backend accepts input_image")
        #expect(provider.id == .chatGPT)
    }

    @Test(.spec("providers/chatgpt-stream-is-cancelled"))
    func streamIsCancelled() async throws {
        let lines = (0..<500).flatMap { index in
            [
                "event: response.output_text.delta",
                #"data: {"type":"response.output_text.delta","delta":"word\#(index) "}"#, "",
            ]
        }
        let client = ScriptedHTTPClient(replies: [.init(lines: lines, delay: .milliseconds(5))])
        let stream = makeProvider(client).stream(userRequest())

        let consumer = Task { () -> (events: Int, error: (any Error)?) in
            var seen = 0
            do {
                for try await _ in stream {
                    seen += 1
                    if seen == 3 { withUnsafeCurrentTask { $0?.cancel() } }
                }
                return (seen, nil)
            } catch {
                return (seen, error)
            }
        }
        let result = await consumer.value

        #expect(result.events <= 4, "No further events follow")
        // A stream whose consumer cancels ends quietly (Swift ends the iteration), or fails with `cancelled`.
        if let error = result.error {
            #expect(ChatGPTErrorMapping.providerError(for: error) == .cancelled)
        }
        for _ in 0..<100 where client.cancelledStreams == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(client.cancelledStreams == 1, "The HTTP request was cancelled")
    }

    @Test(.spec("chatgpt-sign-in/rejected-access-token-is-renewed-once"))
    func rejectedAccessTokenIsRenewedOnce() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(error: "token-revoked"), try reply(stream: "milk-turn2")])
        let tokens = FakeAccessTokenSource(token: "old-token", renewal: .success("new-token"))

        let result = await run(makeProvider(client, tokens: tokens), userRequest())

        #expect(result.error == nil)
        #expect(result.text.hasPrefix("Reminder set"), "The turn is served by ChatGPT")
        #expect(client.requests.count == 2, "One request, then one more")
        #expect(
            client.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == [
                "Bearer old-token", "Bearer new-token",
            ])
        #expect(await tokens.rejectedTokens == ["old-token"], "One renewal")
        #expect(await tokens.endedSessions.isEmpty)
        #expect(client.requests[0].httpBody == client.requests[1].httpBody, "The same request is sent again")
    }

    @Test(.spec("providers/session-rejected-by-openai"))
    func sessionRejectedByOpenAI() async throws {
        // The renewed token is rejected too.
        let client = ScriptedHTTPClient(replies: [try reply(error: "invalid-user")])
        let tokens = FakeAccessTokenSource()
        let result = await run(makeProvider(client, tokens: tokens), userRequest())
        #expect(result.providerError == .unavailable(.signedOut))
        #expect(client.requests.count == 2, "No third request")
        #expect(await tokens.endedSessions == [.signedOut], "The session is deleted")
        #expect(result.events.isEmpty)

        // The renewal itself is refused.
        let refusedClient = ScriptedHTTPClient(replies: [try reply(error: "invalid-user")])
        let refused = FakeAccessTokenSource(renewal: .failure(.unavailable(.signedOut)))
        let second = await run(makeProvider(refusedClient, tokens: refused), userRequest())
        #expect(second.providerError == .unavailable(.signedOut))
        #expect(refusedClient.requests.count == 1)
        #expect(await refused.endedSessions == [.signedOut])
    }

    @Test("a renewal that can't be sent keeps the session")
    func renewalOffline() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(error: "invalid-user")])
        let tokens = FakeAccessTokenSource(renewal: .failure(.network))

        let result = await run(makeProvider(client, tokens: tokens), userRequest())

        #expect(result.providerError == .network)
        #expect(await tokens.endedSessions.isEmpty)
    }

    @Test(.spec("security/access-token-only-to-the-api-host"))
    func accessTokenOnlyToTheAPIHost() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])
        let pluginClient = ScriptedHTTPClient(replies: [.init(lines: ["ok"])])
        let tokens = FakeAccessTokenSource(token: "the-access-token")

        let turn = Task { await run(makeProvider(client, tokens: tokens), userRequest()) }
        // A plugin makes its own request during the turn, through its own client.
        var pluginRequest = URLRequest(url: try #require(URL(string: "https://plugin.example.com/data")))
        pluginRequest.setValue("Bearer plugin-key", forHTTPHeaderField: "Authorization")
        _ = try await pluginClient.send(pluginRequest)
        _ = await turn.value

        let sent = client.requests
        #expect(!sent.isEmpty)
        #expect(sent.allSatisfy { $0.url?.host == "api.openai.com" && $0.url?.scheme == "https" })
        #expect(sent.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer the-access-token" })
        #expect(
            pluginClient.requests.allSatisfy {
                $0.value(forHTTPHeaderField: "Authorization")?.contains("the-access-token") != true
            }, "The plugin's request carries only the plugin's own credentials")
    }

    @Test(.spec("security/redirect-doesn-t-carry-the-token"))
    func redirectFailsWithUnknown() async throws {
        // The HTTP client doesn't follow a redirect that would carry the token, so the provider sees the 302.
        let client = ScriptedHTTPClient(replies: [.init(status: 302, lines: [])])

        let result = await run(makeProvider(client), userRequest())

        #expect(result.providerError == .unknown)
        #expect(client.requests.count == 1, "Nothing is sent again")
    }

    @Test("the request is a POST of the mapped body with the streaming headers")
    func requestShape() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])

        _ = await run(makeProvider(client), userRequest())

        let request = try #require(client.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(request.httpBody))
        #expect(body["model"]?.stringValue == "gpt-6-luna")
    }

    @Test(.spec("chatgpt-sign-in/pick-a-model"))
    func nextTurnUsesThePickedModel() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2"), try reply(stream: "milk-turn2")])
        let picked = ModelChoice("gpt-6-luna")
        let provider = ChatGPTProvider(
            http: client, tokens: FakeAccessTokenSource(), model: { picked.slug }, contextWindow: { _ in 272_000 },
            modelRejected: { _ in })

        _ = await run(provider, userRequest())
        picked.slug = "gpt-5.6-luna"  // the user picks another model in Settings
        _ = await run(provider, userRequest())

        let models = try client.requests.map {
            try JSONDecoder().decode(JSONValue.self, from: try #require($0.httpBody))["model"]?.stringValue
        }
        #expect(models == ["gpt-6-luna", "gpt-5.6-luna"], "The next turn uses the new model")
    }

    @Test("it follows the LLMProvider contract over recorded streams")
    func followsTheContract() async {
        let factory: LLMProviderContract.Factory = { scenario in
            let scripted: ScriptedHTTPClient.Reply
            do {
                switch scenario {
                case .text, .toolResult: scripted = try reply(stream: "milk-turn2")
                case .toolCall:
                    scripted = .init(lines: Self.weatherCall)
                case .oversizedRequest: scripted = try reply(error: "context-too-long")
                case .slowStream:
                    scripted = .init(lines: Self.longText, delay: .milliseconds(10))
                case .image: scripted = try reply(stream: "milk-turn2")
                }
            } catch {
                preconditionFailure("A fixture is missing: \(error)")
            }
            return makeProvider(ScriptedHTTPClient(replies: [scripted]))
        }

        await LLMProviderContract.verify(factory)
        let listed = ChatGPTProvider(
            http: ScriptedHTTPClient(replies: []), tokens: FakeAccessTokenSource(), model: { "gpt-6-luna" },
            isOffered: { $0 == "gpt-6-luna" })
        await LLMProviderContract.unknownModelIsRefused(listed, unknownModel: "gpt-unknown")
    }

    private static let weatherCall = [
        "event: response.output_item.done",
        #"data: {"type":"response.output_item.done","item":{"type":"function_call","id":"fc_1","call_id":"call_9","name":"get_weather","arguments":"{\"city\":\"Lisbon\"}"}}"#,
        "",
        "event: response.completed",
        #"data: {"type":"response.completed","response":{"usage":{"input_tokens":1,"output_tokens":1}}}"#, "",
    ]

    private static let longText: [String] =
        (0..<300).flatMap { _ in
            ["event: response.output_text.delta", #"data: {"type":"response.output_text.delta","delta":"word "}"#, ""]
        } + ["event: response.completed", #"data: {"type":"response.completed","response":{}}"#, ""]
}

/// The model Settings has chosen, read by the provider at the start of each turn.
private final class ModelChoice: @unchecked Sendable {  // SAFETY: `value` is only touched under `lock`.
    private let lock = NSLock()
    private var value: String
    init(_ value: String) { self.value = value }
    var slug: String {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
