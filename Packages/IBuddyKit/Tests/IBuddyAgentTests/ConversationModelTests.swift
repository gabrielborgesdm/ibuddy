import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// Names models from settings the test can change.
final class FakeModelDirectory: ModelDirectory, Sendable {
    private let state: Mutex<ModelChoice>
    private let settings = Mutex<[ProviderID: ModelChoice]>([:])

    init(default choice: ModelChoice) { state = Mutex(choice) }

    func setDefault(_ choice: ModelChoice) { state.withLock { $0 = choice } }
    func currentDefault() -> ModelChoice { state.withLock { $0 } }
    func setSettingsChoice(_ choice: ModelChoice) {
        settings.withLock { $0[ProviderID(choice.providerID)] = choice }
    }

    func defaultChoice() async -> ModelChoice { state.withLock { $0 } }
    func settingsChoice(for provider: ProviderID) async -> ModelChoice {
        settings.withLock { $0[provider] } ?? ModelChoice(providerID: provider.rawValue)
    }
}

/// The real runner and store over two mock providers, with a model directory.
@Suite("A conversation's model and attachments, through the runner")
struct ConversationModelTests {
    struct Rig {
        let stack: PersistenceStack
        let cloud: MockProvider
        let local: MockProvider
        let models: FakeModelDirectory
        let files: FakeAttachmentStore
        let runner: ConversationTurnRunner
        let conversationID: UUID
        var store: ConversationStore { stack.conversations }

        func send(_ text: String, attachments: [InputAttachment] = []) async throws -> [TurnEvent] {
            try await runner.run(TurnInput(conversationID: conversationID, text: text, attachments: attachments))
                .collectAll()
        }

        func resume(with provider: ProviderID?) async throws -> [TurnEvent] {
            try await runner.resume(
                conversationID, surface: .app, deadline: nil, confirmations: nil, provider: provider
            )
            .collectAll()
        }
    }

    func rig(
        cloud: [MockResponse] = [], local: [MockResponse] = [], defaultChoice: ModelChoice,
        cloudVision: Bool = true, mode: RoutingMode = .userDefault, storeURL: URL? = nil
    ) async throws -> Rig {
        let stack = try PersistenceStack(storeURL: storeURL)
        let files = FakeAttachmentStore()
        let cloud = MockProvider(
            id: "cloud", displayName: "Cloud",
            capabilities: .mock(isOnDevice: false, contextWindowTokens: 100_000, supportsVision: cloudVision),
            responses: cloud)
        let local = MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true, contextWindowTokens: 100_000),
            responses: local)
        let models = FakeModelDirectory(default: defaultChoice)
        let orchestrator = Orchestrator(
            catalog: makeCatalog([]), providers: [cloud, local], confirmations: RecordingConfirmationPresenter(),
            routing: {
                // The user's default always follows the directory, as Settings does.
                RoutingConfiguration(mode: mode, defaultProviderID: ProviderID(models.defaultChoiceNow.providerID))
            }, router: OfferEverythingRouter(), attachments: files)
        let conversation = try await stack.conversations.createConversation()
        return Rig(
            stack: stack, cloud: cloud, local: local, models: models, files: files,
            runner: ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator, models: models),
            conversationID: conversation.id)
    }

    // MARK: Conversation's model

    @Test(.spec("model-routing/offered-provider-is-used-for-one-turn-only"))
    func offeredProviderIsUsedForOneTurnOnly() async throws {
        let rig = try await rig(
            cloud: [.failure(.network), .text("Back on the cloud.")], local: [.text("From the device.")],
            defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a", displayName: "GPT A"))

        _ = try await rig.send("hello")
        // The user changes the default while the turn waits. The conversation already saved its own model.
        rig.models.setDefault(ModelChoice(providerID: "local"))
        _ = try await rig.resume(with: "local")
        let next = try await rig.send("and now?")

        #expect(next.text == "Back on the cloud.", "The next message goes to the conversation's model")
        #expect(rig.local.requests.count == 1)
    }

    @Test(.spec("model-routing/retry-after-choosing-another-model"))
    func retryAfterChoosingAnotherModel() async throws {
        let rig = try await rig(
            cloud: [.failure(.network), .text("never")], local: [.text("From the new model.")],
            defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a"))

        let stopped = try await rig.send("hello")
        // The user picks the on-device model in the title, then taps Retry on the card.
        try await rig.store.setModel(ModelChoice(providerID: "local"), for: rig.conversationID)
        let retried = try await rig.resume(with: try #require(stopped.outcome?.stop?.providerID))

        #expect(retried.text == "From the new model.", "The newly chosen model answers the same message")
        #expect(rig.cloud.requests.count == 1)
        let sent = try #require(rig.local.requests.last?.messages.filter { $0.role == .user }.map(\.content))
        #expect(sent == ["hello"], "The message is not sent twice")
    }

    @Test(.spec("model-routing/changing-the-default-keeps-a-conversation-s-choice"))
    func defaultIsSavedWithTheFirstMessage() async throws {
        let rig = try await rig(
            cloud: [.text("never")], local: [.text("On the device."), .text("Still on the device.")],
            defaultChoice: ModelChoice(providerID: "local"))

        _ = try await rig.send("hello")
        let saved = try await rig.store.conversation(rig.conversationID)?.model
        #expect(saved?.providerID == "local", "The default is saved when the first message is sent")

        rig.models.setDefault(ModelChoice(providerID: "cloud", modelID: "gpt-a"))
        let next = try await rig.send("again")

        #expect(next.text == "Still on the device.")
        #expect(rig.cloud.requests.isEmpty)
    }

    @Test(.spec("model-routing/conversations-from-before-the-update-keep-their-model"))
    func conversationsFromBeforeKeepTheirModel() async throws {
        let rig = try await rig(
            cloud: [.text("never")], local: [.text("On the device.")],
            defaultChoice: ModelChoice(providerID: "local"))
        // A conversation from before the update: it has messages and no saved model.
        _ = try await rig.store.append(NewMessage(role: .user, content: "old question"), to: rig.conversationID)
        _ = try await rig.store.append(NewMessage(role: .assistant, content: "old answer"), to: rig.conversationID)
        #expect(try await rig.store.conversation(rig.conversationID)?.model == nil)

        // The one-time pass at launch saves the default, and only then does the user change it.
        _ = try await rig.store.saveModelInConversationsWithoutOne(await rig.models.defaultChoice())
        rig.models.setDefault(ModelChoice(providerID: "cloud", modelID: "gpt-a"))
        let next = try await rig.send("one more")

        #expect(next.text == "On the device.")
        #expect(rig.cloud.requests.isEmpty)
    }

    @Test(.spec("chatgpt-sign-in/picking-in-settings-keeps-a-conversation-s-model"))
    func pickingInSettingsKeepsAConversationsModel() async throws {
        let rig = try await rig(
            cloud: [.text("First."), .text("Second."), .text("Third.")],
            defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a", displayName: "GPT A"))

        _ = try await rig.send("one")
        rig.models.setDefault(ModelChoice(providerID: "cloud", modelID: "gpt-b", displayName: "GPT B"))
        _ = try await rig.send("two")

        #expect(rig.cloud.requests.map(\.modelID) == ["gpt-a", "gpt-a"], "The conversation keeps its saved model")

        // A conversation started afterwards uses the newly picked model.
        let fresh = try await rig.store.createConversation()
        _ = try await rig.runner.run(TurnInput(conversationID: fresh.id, text: "new")).collectAll()
        #expect(rig.cloud.requests.last?.modelID == "gpt-b")
    }

    @Test(.spec("chatgpt-sign-in/a-conversation-keeps-a-model-openai-rejects"))
    func aConversationKeepsAModelOpenAIRejects() async throws {
        let rig = try await rig(
            cloud: [.failure(.unavailable(.modelNotOffered)), .text("With another model.")],
            local: [.text("never")],
            defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a", displayName: "GPT A"))

        let stopped = try await rig.send("hello")

        #expect(stopped.outcome?.stop?.reason == .modelNotOffered)
        #expect(
            stopped.outcome?.stop?.message.contains("at the top of this conversation") == true,
            "The warning points to the model menu in the title")
        let model = try await rig.store.conversation(rig.conversationID)?.model
        #expect(model?.modelID == "gpt-a" && model?.displayName == "GPT A", "The conversation's model is not changed")

        try await rig.store.setModel(ModelChoice(providerID: "cloud", modelID: "gpt-b"), for: rig.conversationID)
        let retried = try await rig.resume(with: "cloud")
        #expect(retried.text == "With another model.")
        #expect(rig.cloud.requests.last?.modelID == "gpt-b", "Retry uses the model chosen since")
    }

    @Test(.spec("model-routing/on-device-conversation-answered-once-with-chatgpt"))
    func offerOfChatGPTInAnOnDeviceConversation() async throws {
        let rig = try await rig(
            cloud: [.text("From ChatGPT.")], local: [.failure(.network), .text("Back on the device.")],
            defaultChoice: ModelChoice(providerID: "local"))
        rig.models.setSettingsChoice(ModelChoice(providerID: "cloud", modelID: "gpt-settings", displayName: "GPT S"))

        _ = try await rig.send("hello")
        let answered = try await rig.resume(with: "cloud")
        let next = try await rig.send("and now?")

        #expect(answered.text == "From ChatGPT.")
        #expect(
            answered.contains {
                if case .answeringModel(let model) = $0 { model.displayName == "GPT S" } else { false }
            },
            "The answer's label can name the Settings model")
        #expect(next.text == "Back on the device.", "The conversation's next turn is served on-device")
        let saved = try await rig.store.messages(in: rig.conversationID).filter { $0.role == .assistant }
        #expect(saved.contains { $0.modelDisplayName == "GPT S" })
    }

    @Test(.spec("chat/choosing-while-an-answer-streams"))
    func choosingWhileAnAnswerStreams() async throws {
        let (held, release) = AsyncStream<Void>.makeStream()
        let streaming = MockResponse(steps: [
            .text("Half "), .until { for await _ in held { return } }, .text("done."),
        ])
        let rig = try await rig(
            cloud: [streaming], local: [.text("From the device.")],
            defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a"))

        let first = Task { try await rig.send("write something long") }
        let deadline = ContinuousClock.now + .seconds(10)
        while rig.cloud.requests.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(!rig.cloud.requests.isEmpty, "The answer started streaming")
        // The user picks the on-device model in the title while the answer streams.
        try await rig.store.setModel(ModelChoice(providerID: "local"), for: rig.conversationID)
        release.yield()

        #expect(try await first.value.text == "Half done.", "The streaming answer continues with its model")
        let next = try await rig.send("and now?")
        #expect(next.text == "From the device.", "The next turn uses the chosen one")
        #expect(rig.cloud.requests.count == 1)
    }

    @Test(.spec("chat/choice-belongs-to-one-conversation"))
    func choiceBelongsToOneConversation() async throws {
        let rig = try await rig(
            cloud: [.text("From ChatGPT.")], local: [.text("From the device.")],
            defaultChoice: ModelChoice(providerID: "local"))
        try await rig.store.setModel(ModelChoice(providerID: "cloud", modelID: "gpt-a"), for: rig.conversationID)
        _ = try await rig.send("hello")

        let fresh = try await rig.store.createConversation()
        let answered = try await rig.runner.run(TurnInput(conversationID: fresh.id, text: "hi")).collectAll()

        #expect(answered.text == "From the device.", "The new conversation uses the default from Settings")
        #expect(try await rig.store.conversation(fresh.id)?.model?.providerID == "local", "…and shows it")
        #expect(rig.cloud.requests.count == 1)
    }

    @Test(.spec("chat/choice-survives-relaunch"))
    func choiceSurvivesRelaunch() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "choice-\(UUID().uuidString)/IBuddy.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let before = try await rig(defaultChoice: ModelChoice(providerID: "local"), storeURL: url)
        let gpt = ModelChoice(providerID: "cloud", modelID: "gpt-a", displayName: "GPT A")
        try await before.store.setModel(gpt, for: before.conversationID)

        // The app is relaunched: a new stack opens the same store, with new providers and runner.
        let after = try await rig(
            cloud: [.text("From ChatGPT.")], local: [.text("never")], defaultChoice: ModelChoice(providerID: "local"),
            storeURL: url)
        #expect(try await after.store.conversation(before.conversationID)?.model == gpt, "It shows that model")
        let answered = try await after.runner.run(
            TurnInput(conversationID: before.conversationID, text: "hello")
        ).collectAll()

        #expect(answered.text == "From ChatGPT.", "…and uses it")
        #expect(after.cloud.requests.first?.modelID == "gpt-a")
        #expect(after.local.requests.isEmpty)
    }

    @Test(.spec("chat-attachments/summarize-a-pdf"))
    func summarizeAPDF() async throws {
        let rig = try await rig(
            cloud: [.text("The lease says rent is due on the first.")],
            defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a"))
        let pdf = rig.files.addDocument("lease.pdf", text: "Rent is due on the first of each month.")

        let events = try await rig.send("summarize this PDF", attachments: [pdf])

        let sent = try #require(rig.cloud.requests.first?.messages.last { $0.role == .user })
        #expect(sent.partsText.contains("Rent is due on the first of each month."), "The model receives the PDF's text")
        #expect(sent.partsText.contains("lease.pdf"))
        #expect(events.text == "The lease says rent is due on the first.")
    }

    @Test(.spec("chat-attachments/what-s-in-this-screenshot"))
    func whatIsInThisScreenshot() async throws {
        let rig = try await rig(
            cloud: [.text("A settings screen.")], defaultChoice: ModelChoice(providerID: "cloud", modelID: "gpt-a"))
        let screenshot = rig.files.addImage("Screenshot", bytes: "screenshot-pixels")

        let events = try await rig.send("what's in this screenshot?", attachments: [screenshot])

        let sent = try #require(rig.cloud.requests.first?.messages.last { $0.role == .user })
        #expect(sent.partsImages.map(\.data) == [Data("screenshot-pixels".utf8)], "The model receives the image")
        #expect(sent.partsText.contains("what's in this screenshot?"))
        #expect(events.text == "A settings screen.")
    }
}

extension FakeModelDirectory {
    /// The default as it stands now, read without waiting.
    var defaultChoiceNow: ModelChoice { currentDefault() }
}
