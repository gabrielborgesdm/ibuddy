import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

private func photos(_ count: Int, in store: FakeAttachmentStore) -> [InputAttachment] {
    (1...count).map { store.addImage("Photo \($0)") }
}

@Suite("Routing a message with images (turns)")
struct ImageRoutingTurnTests {
    private func vision(_ window: Int = 100_000) -> ProviderCapabilities {
        .mock(isOnDevice: false, contextWindowTokens: window, supportsVision: true)
    }

    private func local(vision: Bool = false, window: Int = 100_000) -> MockProvider {
        MockProvider(
            id: "local", displayName: "Local",
            capabilities: .mock(
                isOnDevice: true, contextWindowTokens: window, supportsVision: vision, tokensPerImage: 600),
            responses: [.text("Local answer.")])
    }

    private func cloud(responses: [MockResponse] = [.text("Cloud answer.")]) -> MockProvider {
        MockProvider(id: "cloud", displayName: "Cloud", capabilities: vision(), responses: responses)
    }

    private func run(
        _ providers: [MockProvider], store: FakeAttachmentStore, messages: [ChatMessage],
        configuration: RoutingConfiguration, modelIDs: [ProviderID: String] = [:], provider: ProviderID? = nil,
        conversation: ProviderID? = nil
    ) async throws -> [TurnEvent] {
        let orchestrator = Orchestrator(
            catalog: makeCatalog([]), providers: providers, confirmations: RecordingConfirmationPresenter(),
            routing: { configuration }, router: OfferEverythingRouter(), attachments: store)
        return try await orchestrator.run(
            TurnRequest(
                messages: messages, provider: provider, conversationProviderID: conversation, modelIDs: modelIDs)
        ).collectAll()
    }

    @Test(.spec("model-routing/switching-mode-moves-an-image-to-a-model-that-can-read-it"))
    func switchingModeMovesTheImage() async throws {
        let store = FakeAttachmentStore()
        let (blind, seeing) = (local(), cloud())

        let events = try await run(
            [blind, seeing], store: store, messages: [.user("what is this?", with: photos(1, in: store))],
            configuration: RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "local"))

        #expect(events.text == "Cloud answer.")
        #expect(blind.requests.isEmpty, "The model that can't read it was never asked")
        #expect(events.contains { if case .providerChanged(let id) = $0 { id == "cloud" } else { false } })
        #expect(seeing.requests.first?.messages.last { $0.role == .user }?.partsImages.count == 1)
    }

    @Test("a model that can't read the image stops the turn before anything is sent")
    func stopsBeforeSending() async throws {
        let store = FakeAttachmentStore()
        let (blind, seeing) = (local(), cloud())

        let events = try await run(
            [blind, seeing], store: store, messages: [.user("what is this?", with: photos(1, in: store))],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"))

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .cannotReadImages && stop.offer?.id == "cloud")
        #expect(blind.requests.isEmpty && seeing.requests.isEmpty, "Nothing was sent anywhere")
    }

    @Test("sending too many images stops the turn with the number the model takes")
    func tooManyImagesAtTurnTime() async throws {
        let store = FakeAttachmentStore()
        let seeingLocal = local(vision: true, window: 4_096)
        let seeingCloud = cloud()

        let events = try await run(
            [seeingLocal, seeingCloud], store: store, messages: [.user("compare", with: photos(8, in: store))],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"))

        let stop = try #require(events.outcome?.stop)
        guard case .tooManyImages(let limit) = stop.reason else {
            Issue.record("Expected tooManyImages, got \(stop.reason)")
            return
        }
        #expect(limit >= 1 && limit < 8)
        #expect(stop.offer?.id == "cloud", "A model that takes them is offered")
        #expect(seeingLocal.requests.isEmpty && seeingCloud.requests.isEmpty)
    }

    /// The composer reads the number once, without the text.
    ///
    /// It holds only if a message with that many images is answered whatever the user typed, with whichever tools the
    /// turn offers.
    @Test(.spec("chat-attachments/the-image-limit-doesn-t-change-while-typing"))
    func limitHoldsWhateverIsTyped() async throws {
        let tools = (1...3).map {
            FakeTool(name: "tool_\($0)", description: String(repeating: "Looks up something useful. ", count: 40))
        }
        let window = 8_192
        let composerSide = Orchestrator(
            catalog: makeCatalog(tools), providers: [local(vision: true, window: window)],
            confirmations: RecordingConfirmationPresenter(), router: OfferEverythingRouter())
        let limit = try #require(await composerSide.providerStatuses().first?.maxImagesPerMessage)
        #expect(
            await composerSide.providerStatuses().first?.maxImagesPerMessage == limit, "It reads the same each time")
        #expect(limit >= 1)

        for typed in ["h", "what's in these?", String(repeating: "word ", count: 300)] {
            let store = FakeAttachmentStore()
            let provider = local(vision: true, window: window)
            let orchestrator = Orchestrator(
                catalog: makeCatalog(tools), providers: [provider], confirmations: RecordingConfirmationPresenter(),
                routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: "local") },
                router: OfferEverythingRouter(), attachments: store)

            let events = try await orchestrator.run(
                TurnRequest(messages: [.user(typed, with: photos(limit, in: store))])
            ).collectAll()

            #expect(
                events.outcome?.stop == nil,
                "\(String(describing: events.outcome?.stop?.reason)) limit \(limit): \(limit) images with \(typed.count) characters typed are answered"
            )
            #expect(provider.requests.first?.messages.last { $0.role == .user }?.partsImages.count == limit)
        }
    }

    @Test(.spec("model-routing/on-device-conversation-answered-once-with-chatgpt"))
    func offerUsesSettingsModel() async throws {
        let store = FakeAttachmentStore()
        let (blind, seeing) = (local(), cloud())

        // The conversation is on-device and named no ChatGPT model. The one-turn offer is answered by the cloud
        // provider with its own default, which is the model chosen in Settings.
        _ = try await run(
            [blind, seeing], store: store, messages: [.user("hi")],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"), provider: "cloud",
            conversation: "local")

        #expect(seeing.requests.first?.modelID == nil)
        #expect(blind.requests.isEmpty)
    }

    @Test(.spec("model-routing/conversation-s-chosen-model-is-used"))
    func conversationsChosenModelIsUsed() async throws {
        let store = FakeAttachmentStore()
        let (onDevice, remote) = (local(), cloud())

        let events = try await run(
            [onDevice, remote], store: store, messages: [.user("hi")],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"),
            modelIDs: ["cloud": "gpt-5"], conversation: "cloud")

        #expect(events.text == "Cloud answer.")
        #expect(remote.requests.first?.modelID == "gpt-5", "The request names the conversation's model")
        #expect(onDevice.requests.isEmpty)
    }

    @Test(.spec("model-routing/changing-the-default-keeps-a-conversation-s-choice"))
    func changingTheDefaultKeepsAConversationsChoice() async throws {
        let store = FakeAttachmentStore()
        let (onDevice, remote) = (local(), cloud())

        // The user's default was changed to the cloud model, but the conversation saved on-device.
        let events = try await run(
            [onDevice, remote], store: store, messages: [.user("hi")],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"),
            conversation: "local")

        #expect(events.text == "Local answer.")
        #expect(remote.requests.isEmpty)
    }

    @Test(.spec("model-routing/changing-the-default-keeps-a-conversation-s-choice"))
    func defaultStillAppliesToANewConversation() async throws {
        let store = FakeAttachmentStore()
        let (onDevice, remote) = (local(), cloud())

        let events = try await run(
            [onDevice, remote], store: store, messages: [.user("hi")],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"))

        #expect(events.text == "Cloud answer.")
    }

    @Test(.spec("chat-attachments/attachment-in-a-conversation-with-restricted-data"))
    func attachmentInARestrictedConversation() async throws {
        let store = FakeAttachmentStore()
        let note = store.addDocument("lease.pdf", text: "Rent is due.")
        let (onDevice, remote) = (local(), cloud())

        let events = try await run(
            [onDevice, remote], store: store, messages: [.user("summarize", with: [note])],
            configuration: RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "cloud", staysOnDevice: true))

        #expect(events.text == "Local answer.")
        #expect(remote.requests.isEmpty, "No request containing the PDF's text reaches a cloud provider")
        #expect(onDevice.requests.first?.messages.last { $0.role == .user }?.partsText.contains("Rent is due.") == true)
    }

    @Test(.spec("security/attachment-goes-only-to-the-conversation-s-model"))
    func attachmentGoesOnlyToTheConversationsModel() async throws {
        let store = FakeAttachmentStore()
        let note = store.addDocument("lease.pdf", text: "Rent is due.")
        let (onDevice, remote) = (local(), cloud())

        _ = try await run(
            [onDevice, remote], store: store, messages: [.user("summarize", with: [note])],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"),
            conversation: "local")

        #expect(remote.requests.isEmpty)
        #expect(onDevice.requests.count == 1)
    }

    @Test(.spec("security/attachment-in-a-restricted-turn-stays-on-the-device"))
    func attachmentInARestrictedTurn() async throws {
        let store = FakeAttachmentStore()
        let note = store.addDocument("lease.pdf", text: "Rent is due.")
        let (onDevice, remote) = (local(), cloud())
        var history = ChatMessage.user("summarize", with: [note])
        history.cloudAllowed = false
        history.restrictedBy = "ibuddy.diary"

        let events = try await run(
            [onDevice, remote], store: store, messages: [history],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"), conversation: "cloud")

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .dataMustStayOnDevice && stop.offer?.id == "local")
        #expect(remote.requests.isEmpty, "Nothing is sent to OpenAI")
    }

    @Test(.spec("chat-attachments/a-stopped-image-turn-is-answered-by-a-new-message"))
    func aStoppedImageTurnIsAnsweredByANewMessage() async throws {
        let store = FakeAttachmentStore()
        let blind = local()
        let first = try await run(
            [blind], store: store, messages: [.user("look", with: photos(1, in: store))],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"))
        #expect(first.outcome?.stop?.reason == .noModelCanReadImages)
        #expect(first.outcome?.stop?.offer == nil)
        #expect(blind.requests.isEmpty, "Nothing was sent")

        let second = try await run(
            [blind], store: store, messages: [.user("never mind, just talk")],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"))

        #expect(second.text == "Local answer.", "A message without the photo is answered")
    }

    @Test(.spec("chat-attachments/model-can-t-read-images"))
    func modelCannotReadImages() async throws {
        let store = FakeAttachmentStore()
        let (blind, remote) = (local(), cloud())
        let events = try await run(
            [blind, remote], store: store, messages: [.user("what is this?", with: photos(1, in: store))],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"))

        let stop = try #require(events.outcome?.stop)
        #expect(stop.message == "Local can't see images.")
        #expect(stop.offer?.displayName == "Cloud")
        #expect(blind.requests.isEmpty && remote.requests.isEmpty, "No request is sent")
    }

    @Test(.spec("chat-attachments/images-sent-when-no-model-can-read-them"))
    func noModelCanReadThem() async throws {
        let store = FakeAttachmentStore()
        let down = MockProvider(
            id: "cloud", displayName: "Cloud", capabilities: vision(), availability: .unavailable(.signedOut))

        let blind = local()
        let events = try await run(
            [blind, down], store: store, messages: [.user("what is this?", with: photos(1, in: store))],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"))

        let stop = try #require(events.outcome?.stop)
        #expect(stop.message == "No model can see images right now.")
        #expect(stop.offer == nil)
        #expect(blind.requests.isEmpty && down.requests.isEmpty, "Nothing was sent")
    }

    @Test(.spec("chat-attachments/sending-too-many-images-stops-the-turn"))
    func sendingTooManyImages() async throws {
        let store = FakeAttachmentStore()
        let (small, remote) = (local(vision: true, window: 4_096), cloud())
        let events = try await run(
            [small, remote], store: store, messages: [.user("compare", with: photos(9, in: store))],
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"))

        let stop = try #require(events.outcome?.stop)
        #expect(stop.message.contains("can take up to") && stop.message.contains("images in one message"))
        #expect(stop.offer?.displayName == "Cloud")
        #expect(small.requests.isEmpty && remote.requests.isEmpty, "No request is sent")
    }
}
