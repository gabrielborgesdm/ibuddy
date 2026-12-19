import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// Turns served by the real ChatGPT provider over recorded answers, and what stops them.
@Suite("ChatGPT stops")
struct ChatGPTStopTests {
    private let secret = "TOP-SECRET-DATA"

    private struct Turn {
        let stop: ProviderStop
        let client: ScriptedHTTPClient
        let local: MockProvider
    }

    // MARK: With ChatGPT's provider

    private func chatGPT(_ client: ScriptedHTTPClient) -> ChatGPTProvider {
        ChatGPTProvider(
            http: client, tokens: FakeAccessTokenSource(), model: { "gpt-6-luna" }, contextWindow: { _ in 272_000 },
            modelRejected: { _ in })
    }

    @Test(.spec("providers/restricted-content-never-reaches-chatgpt"))
    func restrictedContentNeverReachesChatGPT() async throws {
        let client = ScriptedHTTPClient(replies: [.init(status: 200, lines: [])])
        let local = MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true), responses: [.text("never")])
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([]), providers: [chatGPT(client), local],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: ProviderID.chatGPT) })
        let restricted = ChatMessage.user("My diary says \(secret)").labelled(
            by: EffectivePolicy(trust: .trusted, cloudAllowed: false, restrictedBy: "test.plugin"))

        let events = try await orchestrator.run(TurnRequest(messages: [restricted])).collectAll()

        #expect(client.requests.isEmpty, "No request is sent to OpenAI")
        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .dataMustStayOnDevice)
        #expect(stop.offer?.id == "local", "It offers to answer on-device")
    }

    @Test(.spec("providers/plan-limit-reached-before-the-answer"))
    func planLimitReachedBeforeTheAnswer() async throws {
        let fixture = try ChatGPTFixtures.error("usage-limit")
        let client = ScriptedHTTPClient(replies: [.init(status: fixture.status, lines: fixture.lines)])
        let local = MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true), responses: [.text("never")])
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([]), providers: [chatGPT(client), local],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: ProviderID.chatGPT) })

        let events = try await orchestrator.run(TurnRequest(messages: [.user("hello")])).collectAll()

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .unavailable(.usageLimitReached), "ChatGPT's plan limit is reached")
        #expect(stop.offer?.id == "local", "Manage usage is the fix, and Answer on-device is the offer")
        #expect(client.requests.count == 1)
        #expect(local.requests.isEmpty, "The on-device model is not asked")
    }

    // MARK: ChatGPT's own stops, through the orchestrator

    private func chatGPTTurn(
        _ fixture: String? = nil, model: @escaping @Sendable () -> String? = { "gpt-6-luna" },
        tokens: FakeAccessTokenSource = FakeAccessTokenSource(), rejected: RejectedModelLog = RejectedModelLog()
    ) async throws -> Turn {
        let replies: [ScriptedHTTPClient.Reply]
        if let fixture {
            let error = try ChatGPTFixtures.error(fixture)
            replies = [.init(status: error.status, lines: error.lines)]
        } else {
            replies = []
        }
        let client = ScriptedHTTPClient(replies: replies)
        let provider = ChatGPTProvider(
            http: client, tokens: tokens, model: model, contextWindow: { _ in 272_000 },
            modelRejected: { rejected.add($0) })
        let local = MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true), responses: [.text("never")])
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([]), providers: [provider, local],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: ProviderID.chatGPT) })

        let events = try await orchestrator.run(TurnRequest(messages: [.user("hello")])).collectAll()

        return Turn(stop: try #require(events.outcome?.stop), client: client, local: local)
    }

    @Test(.spec("chatgpt-sign-in/chosen-model-is-rejected-during-a-turn"))
    func chosenModelIsRejectedDuringATurn() async throws {
        let rejected = RejectedModelLog()

        let result = try await chatGPTTurn("unknown-model", rejected: rejected)

        #expect(rejected.slugs == ["gpt-6-luna"], "The model list is read again, rejecting the chosen model")
        #expect(result.stop.reason == .modelNotOffered)
        #expect(result.stop.offer?.id == "local", "Retry and Answer on-device")
        #expect(result.local.requests.isEmpty)
    }

    @Test(.spec("chatgpt-sign-in/nothing-is-sent-before-the-welcome-is-accepted"))
    func nothingIsSentBeforeTheWelcomeIsAccepted() async throws {
        // The app gives the provider no model until Continue is tapped on the welcome sheet.
        let result = try await chatGPTTurn(model: { nil })

        #expect(result.client.requests.isEmpty, "Nothing is sent to OpenAI")
        #expect(result.stop.reason == .unavailable(.missingConfiguration), "ChatGPT isn't set up yet")
        #expect(result.stop.offer?.id == "local", "Open Settings is the fix, and Answer on-device is the offer")
    }

    @Test(.spec("chatgpt-sign-in/plan-ends-after-sign-in"))
    func planEndsAfterSignIn() async throws {
        let tokens = FakeAccessTokenSource()

        let result = try await chatGPTTurn("not-eligible", tokens: tokens)

        #expect(await tokens.endedSessions == [.planNotEligible], "The stored session is deleted")
        #expect(result.stop.reason == .unavailable(.planNotEligible))
        #expect(result.stop.offer?.id == "local", "Answer on-device is offered")
    }

    @Test(.spec("chatgpt-sign-in/refresh-token-expired"))
    func refreshTokenExpired() async throws {
        // The account found no session it could renew, so it reports signed out.
        let result = try await chatGPTTurn(tokens: FakeAccessTokenSource(missingReason: .signedOut))

        #expect(result.stop.reason == .unavailable(.signedOut))
        #expect(result.stop.providerID == .chatGPT, "ChatGPT is still the default, so Sign in leads back to it")
        #expect(result.stop.offer?.id == "local", "Sign in and Answer on-device")
        #expect(result.client.requests.isEmpty)
    }

    @Test(.spec("providers/session-rejected-by-openai"))
    func sessionRejectedByOpenAI() async throws {
        let tokens = FakeAccessTokenSource(renewal: .failure(.unavailable(.signedOut)))

        let result = try await chatGPTTurn("token-revoked", tokens: tokens)

        #expect(await tokens.endedSessions == [.signedOut], "The session is deleted")
        #expect(result.stop.reason == .unavailable(.signedOut))
        #expect(result.stop.offer?.id == "local", "Sign in and Answer on-device")
    }

    @Test(.spec("providers/chatgpt-rate-limits-a-request"))
    func chatGPTRateLimitsARequest() async throws {
        let result = try await chatGPTTurn("rate-limited")

        #expect(result.client.requests.count == 1, "The request isn't repeated")
        #expect(result.stop.reason == .rateLimited)
        #expect(result.stop.offer?.id == "local", "Retry and Answer on-device")
    }

    @Test(.spec("security/token-not-in-error-messages-or-history"))
    func tokenNotInErrorMessagesOrHistory() async throws {
        let token = "SECRET-ACCESS-TOKEN-ZZZ"
        let renewed = "SECRET-RENEWED-TOKEN-ZZZ"
        let fixture = try ChatGPTFixtures.error("token-revoked")
        let client = ScriptedHTTPClient(replies: [.init(status: fixture.status, lines: fixture.lines)])
        let tokens = FakeAccessTokenSource(token: token, renewal: .failure(.unavailable(.signedOut)))
        let provider = ChatGPTProvider(
            http: client, tokens: tokens, model: { "gpt-6-luna" }, contextWindow: { _ in 272_000 },
            modelRejected: { _ in })
        let local = MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true), responses: [.text("never")])
        let stack = try PersistenceStack(storeURL: nil)
        let conversation = try await stack.conversations.createConversation()
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([]), providers: [provider, local],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: ProviderID.chatGPT) })
        let runner = ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator)

        let events = try await runner.run(TurnInput(conversationID: conversation.id, text: "hello")).collectAll()

        #expect(
            client.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)",
            "The token really was in the request")
        let stop = try #require(events.outcome?.stop)
        let saved = try await stack.conversations.messages(in: conversation.id)
        #expect(saved.contains { $0.providerStop != nil }, "The stop was saved")
        let everything = [String(describing: events), String(describing: saved), stop.message].joined(separator: "\n")
        for secret in [token, renewed, "Bearer"] {
            #expect(
                !everything.contains(secret), "Neither the shown message nor the saved conversation holds \(secret)")
        }
    }
}

/// The models ChatGPT's provider reported as rejected.
final class RejectedModelLog: Sendable {
    private let storage = Mutex<[String]>([])
    var slugs: [String] { storage.withLock { $0 } }
    func add(_ slug: String) { storage.withLock { $0.append(slug) } }
}
