import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// A conversation that a provider stopped, and the user's choices afterwards, through the real runner and store.
@Suite("Stopped turns")
struct ProviderStopTests {
    let secret = "TOP-SECRET-DATA"

    struct Rig {
        let stack: PersistenceStack
        let cloud: MockProvider
        let local: MockProvider
        let runner: ConversationTurnRunner
        let conversationID: UUID
        var store: ConversationStore { stack.conversations }

        func send(_ text: String, in conversationID: UUID? = nil) async throws -> [TurnEvent] {
            try await runner.run(TurnInput(conversationID: conversationID ?? self.conversationID, text: text))
                .collectAll()
        }

        func resumeStream(with provider: ProviderID?) -> AsyncThrowingStream<TurnEvent, any Error> {
            runner.resume(conversationID, surface: .app, deadline: nil, confirmations: nil, provider: provider)
        }

        func resume(with provider: ProviderID?) async throws -> [TurnEvent] {
            try await resumeStream(with: provider).collectAll()
        }

        func stopMessages() async throws -> [StoredMessage] {
            try await store.messages(in: conversationID).filter { $0.stop != nil }
        }
    }

    func rig(
        tools: [any AssistantTool] = [], cloud: [MockResponse] = [], local: [MockResponse] = [],
        localAvailability: ProviderAvailability = .available,
        mode: RoutingMode = .userDefault, defaultProvider: ProviderID? = "cloud"
    ) async throws -> Rig {
        let stack = try PersistenceStack(storeURL: nil)
        let cloud = MockProvider(
            id: "cloud", displayName: "Cloud", capabilities: .mock(isOnDevice: false), responses: cloud)
        let local = MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true), availability: localAvailability,
            responses: local)
        let configuration = RoutingConfiguration(mode: mode, defaultProviderID: defaultProvider)
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), providers: [cloud, local],
            routing: { configuration })
        let conversation = try await stack.conversations.createConversation()
        return Rig(
            stack: stack, cloud: cloud, local: local,
            runner: ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator),
            conversationID: conversation.id)
    }

    func restrictedTool() -> FakeTool {
        FakeTool(name: "secret") { [secret] _, _ in ToolOutput(forModel: .string(secret), cloudAllowed: false) }
    }

    // MARK: Answering a stopped turn

    @Test(.spec("model-routing/answer-on-device-after-a-stop"))
    func answerOnDeviceAfterAStop() async throws {
        let rig = try await rig(cloud: [.failure(.unavailable(.usageLimitReached))], local: [.text("Answered here.")])

        let stopped = try await rig.send("hello")
        #expect(stopped.outcome?.stop?.reason == .unavailable(.usageLimitReached))
        #expect(rig.local.requests.isEmpty)

        let answered = try await rig.resume(with: "local")

        #expect(answered.text == "Answered here.")
        #expect(answered.outcome?.isCompleted == true)
        let saved = try await rig.store.messages(in: rig.conversationID)
        #expect(saved.map(\.role) == [.user, .assistant, .assistant])
        #expect(saved[1].stop?.retired == true, "The warning stays as a note above the answer")
        #expect(saved[2].content == "Answered here.")
        let sent = try #require(rig.local.requests.last?.messages)
        #expect(sent.filter { $0.role == .user }.map(\.content) == ["hello"], "The message is not sent again")
    }

    @Test(
        "a note a tool pointed to before the stop can still be cited by the model that answers",
        .spec("chat/notes-found-before-a-stop-can-still-be-cited-after-it"))
    func notesIssuedBeforeAStopCanBeCitedAfterIt() async throws {
        let notes = FakeTool(name: "find_note") { _, _ in
            ToolOutput(
                forModel: .string("The flight is in [Trip](ibuddy-source://k1)."),
                citations: [
                    SourceCitation(
                        key: "k1", kind: .note, title: "Trip", sourceID: "vault", documentID: "Trips/Lisbon.md")
                ])
        }
        let rig = try await self.rig(
            tools: [notes], cloud: [.toolCall(name: "find_note", arguments: .object([:])), .failure(.network)])

        let stopped = try await rig.send("when do I fly?")
        let issued = try #require(
            stopped.compactMap { if case .noteCitation(let citation) = $0 { citation } else { nil } }.first)
        #expect(stopped.outcome?.stop?.reason == .network)
        #expect(try await rig.stopMessages().first?.providerStop?.stop.issuedNotes == [issued])
        rig.local.enqueue(.text("You fly on 14 March ([Trip](ibuddy-source://\(issued.id)))."))

        let answered = try await rig.resume(with: "local")

        let again = answered.compactMap { if case .noteCitation(let citation) = $0 { citation } else { nil } }
        #expect(again == [issued], "The chat is told the ids again, so its chips open")
        let saved = try await rig.store.messages(in: rig.conversationID)
        let answer = try #require(saved.last { $0.role == .assistant && !$0.content.isEmpty })
        #expect(answer.noteSources == [issued], "The answer is saved with the note it links to")

        // The ids survive the app being closed: a runner that never saw the first turn resumes from the store.
        let second = try await self.rig(
            tools: [notes], cloud: [.toolCall(name: "find_note", arguments: .object([:])), .failure(.network)])
        let first = try await second.send("when do I fly?")
        let id = try #require(
            first.compactMap { if case .noteCitation(let citation) = $0 { citation.id } else { nil } }.first)
        second.local.enqueue(.text("Soon ([Trip](ibuddy-source://\(id)))."))
        let relaunched = ConversationTurnRunner(
            store: second.store,
            orchestrator: makeOrchestrator(
                catalog: makeCatalog([notes]), providers: [second.cloud, second.local],
                routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud") }))
        _ = try await relaunched.resume(
            second.conversationID, surface: .app, deadline: nil, confirmations: nil, provider: "local"
        ).collectAll()
        let reloaded = try await second.store.messages(in: second.conversationID)
        #expect(reloaded.last { $0.role == .assistant && !$0.content.isEmpty }?.noteSources.map(\.id) == [id])
    }

    @Test(.spec("model-routing/tools-already-run-are-not-run-again"))
    func toolsAlreadyRunAreNotRunAgain() async throws {
        let reminder = createReminder()
        let rig = try await rig(
            tools: [reminder],
            cloud: [.toolCall(name: "create_reminder", arguments: .object([:])), .failure(.network)],
            local: [.text("The reminder is set.")])

        let stopped = try await rig.send("remind me")
        #expect(stopped.outcome?.stop?.reason == .network)
        #expect(reminder.calls.count == 1)

        let answered = try await rig.resume(with: "local")

        #expect(reminder.calls.count == 1, "The reminder is not added a second time")
        #expect(answered.text == "The reminder is set.")
        let sent = try #require(rig.local.requests.last)
        #expect(toolResults(in: sent).count == 1, "The device continues from the reminder's result")
    }

    @Test(.spec("model-routing/offered-provider-is-used-for-one-turn-only"))
    func offeredProviderIsUsedForOneTurnOnly() async throws {
        let rig = try await rig(
            cloud: [.failure(.network), .text("Back on the cloud.")], local: [.text("From the device.")])

        _ = try await rig.send("hello")
        _ = try await rig.resume(with: "local")
        let next = try await rig.send("and now?")

        #expect(next.text == "Back on the cloud.", "The new message goes to the default provider")
        #expect(rig.local.requests.count == 1)
    }

    @Test(.spec("model-routing/retry-uses-the-same-provider"))
    func retryUsesTheSameProvider() async throws {
        let rig = try await rig(cloud: [.failure(.network), .text("Here you go.")], local: [.text("never")])

        let stopped = try await rig.send("hello")
        let retried = try await rig.resume(with: try #require(stopped.outcome?.stop?.providerID))

        #expect(retried.text == "Here you go.", "The provider that could be reached now answers")
        #expect(rig.local.requests.isEmpty)
        #expect(rig.cloud.requests.count == 2)
    }

    @Test(.spec("model-routing/retry-that-stops-again"))
    func retryThatStopsAgain() async throws {
        let rig = try await rig(cloud: [.failure(.network), .failure(.rateLimited)], local: [.text("never")])

        _ = try await rig.send("hello")
        let again = try await rig.resume(with: "cloud")

        #expect(again.outcome?.stop?.reason == .rateLimited)
        let warnings = try await rig.stopMessages()
        #expect(warnings.count == 1, "One warning for the turn")
        #expect(warnings.first?.providerStop?.stop.reason == .rateLimited, "It shows the latest reason")
        #expect(warnings.first?.providerStop?.isLive == true)
    }

    @Test(.spec("model-routing/a-new-message-retires-the-warning-s-actions"))
    func aNewMessageRetiresTheWarning() async throws {
        let rig = try await rig(cloud: [.failure(.network), .text("Fine now.")], local: [.text("never")])

        _ = try await rig.send("hello")
        let live = try await rig.stopMessages()
        #expect(live.first?.providerStop?.isLive == true)

        _ = try await rig.send("hello again")

        let retired = try await rig.stopMessages()
        #expect(retired.first?.providerStop?.isLive == false, "The warning stays as a note without actions")
        #expect(retired.first?.providerStop?.stop.reason == .network, "It still says what happened")
        let events = await rig.resumeStream(with: "local").collectAllCapturingError()
        #expect(events.error as? TurnError == .nothingToResume, "The stopped message is not answered later")
        #expect(rig.local.requests.isEmpty)
    }

    @Test("a stop that was answered can't be answered a second time")
    func answeredStopCannotBeResumedAgain() async throws {
        let rig = try await rig(cloud: [.failure(.network)], local: [.text("Once.")])

        _ = try await rig.send("hello")
        _ = try await rig.resume(with: "local")
        let second = await rig.resumeStream(with: "local").collectAllCapturingError()

        #expect(second.error as? TurnError == .nothingToResume)
        #expect(rig.local.requests.count == 1)
    }

    @Test("a stop is read back after the app is relaunched, and can still be answered")
    func stopSurvivesARelaunch() async throws {
        let rig = try await rig(cloud: [.failure(.unavailable(.signedOut))], local: [.text("Still answered.")])
        _ = try await rig.send("hello")

        // A new runner over the same saved conversation, as after a relaunch.
        let orchestrator = makeOrchestrator(catalog: makeCatalog([]), providers: [rig.cloud, rig.local])
        let relaunched = ConversationTurnRunner(store: rig.store, orchestrator: orchestrator)

        let saved = try await rig.stopMessages()
        let stop = try #require(saved.first?.providerStop)
        #expect(stop.stop.reason == .unavailable(.signedOut))
        #expect(stop.stop.offer?.id == "local")
        #expect(stop.isLive)
        let answered = try await relaunched.resume(
            rig.conversationID, surface: .app, deadline: nil, confirmations: nil, provider: "local"
        ).collectAll()
        #expect(answered.text == "Still answered.")
    }

    // MARK: No provider can serve

    @Test(.spec("model-routing/no-provider-can-serve"))
    func noProviderCanServe() async throws {
        let rig = try await rig(
            cloud: [.text("never")], local: [.text("Now it works.")], localAvailability: .unavailable(.turnedOffByUser),
            mode: .fallbackChain, defaultProvider: nil)
        rig.cloud.setAvailability(.unavailable(.missingConfiguration))

        let stopped = try await rig.send("hello")

        let stop = try #require(stopped.outcome?.stop)
        #expect(stop.offer == nil, "There is nothing to offer")
        #expect(stop.message == UnavailableReason.turnedOffByUser.userMessage)
        #expect(stop.issues == [.init(providerName: "Cloud", reason: .missingConfiguration)], "Each reason is listed")
        #expect(rig.cloud.requests.isEmpty && rig.local.requests.isEmpty)

        // Once one is fixed, Retry answers the same message.
        rig.local.setAvailability(.available)
        let retried = try await rig.resume(with: try #require(stop.providerID))

        #expect(retried.text == "Now it works.")
        let sent = try #require(rig.local.requests.last?.messages)
        #expect(sent.filter { $0.role == .user }.map(\.content) == ["hello"])
    }

    @Test(.spec("model-routing/on-device-only-with-model-unavailable"))
    func onDeviceOnlyWithModelUnavailable() async throws {
        let rig = try await rig(
            cloud: [.text("never")], local: [.text("Ready now.")], localAvailability: .unavailable(.modelNotReady),
            mode: .onDeviceOnly)

        let stopped = try await rig.send("hello")

        let stop = try #require(stopped.outcome?.stop)
        #expect(stop.reason == .unavailable(.modelNotReady))
        #expect(stop.offer == nil, "On-device only never offers the cloud")
        #expect(stop.message.contains(UnavailableReason.modelNotReady.userMessage))
        #expect(rig.cloud.requests.isEmpty, "No cloud provider is contacted")

        rig.local.setAvailability(.available)
        let retried = try await rig.resume(with: "local")
        #expect(retried.text == "Ready now.")
    }
}

extension AsyncThrowingStream where Element == TurnEvent, Failure == any Error {
    /// The events delivered and the error the stream ended with, if any.
    fileprivate func collectAllCapturingError() async -> (events: [TurnEvent], error: (any Error)?) {
        var events: [TurnEvent] = []
        do {
            for try await event in self { events.append(event) }
            return (events, nil)
        } catch {
            return (events, error)
        }
    }
}
