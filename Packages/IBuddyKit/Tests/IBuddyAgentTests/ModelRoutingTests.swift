import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

func routingStatus(
    _ id: String, onDevice: Bool, _ availability: ProviderAvailability = .available
) -> ProviderStatus {
    ProviderStatus(id: ProviderID(id), displayName: id.capitalized, isOnDevice: onDevice, availability: availability)
}

@Suite("Model routing (in a turn)")
struct ModelRoutingTurnTests {
    private let secret = "TOP-SECRET-DATA"

    private func cloud(
        _ responses: [MockResponse] = [], _ availability: ProviderAvailability = .available
    ) -> MockProvider {
        MockProvider(
            id: "cloud", displayName: "Cloud", capabilities: .mock(isOnDevice: false), availability: availability,
            responses: responses)
    }

    private func local(
        _ responses: [MockResponse] = [], _ availability: ProviderAvailability = .available
    ) -> MockProvider {
        MockProvider(
            id: "on-device", displayName: "On-device", capabilities: .mock(isOnDevice: true),
            availability: availability, responses: responses)
    }

    private let preferCloud = RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud")
    private let switching = RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "cloud")

    private func run(
        _ providers: [MockProvider], config: RoutingConfiguration? = nil, tools: [any AssistantTool] = [],
        messages: [ChatMessage] = [.user("hello")]
    ) async throws -> [TurnEvent] {
        let chosen = config ?? preferCloud
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), providers: providers, routing: { chosen })
        return try await orchestrator.run(TurnRequest(messages: messages)).collectAll()
    }

    // MARK: Choosing

    @Test(.spec("model-routing/default-provider-is-used"))
    func defaultProviderIsUsed() async throws {
        let cloud = cloud([.text("From the cloud.")])
        let local = local([.text("From the device.")])

        let events = try await run([local, cloud], config: preferCloud)

        #expect(events.text == "From the cloud.")
        #expect(events.providerChanges == ["cloud"], "The user is told which provider answered")
        #expect(local.requests.isEmpty)
    }

    @Test(.spec("model-routing/no-default-chosen"))
    func noDefaultChosen() async throws {
        let cloud = cloud([.text("From the cloud.")])
        let local = local([.text("From the device.")])

        let events = try await run([cloud, local], config: RoutingConfiguration())

        #expect(events.text == "From the device.")
        #expect(events.providerChanges == ["on-device"])
        #expect(cloud.requests.isEmpty)
    }

    @Test(.spec("model-routing/new-users-start-with-the-preferred-model-only"))
    func newUsersStartWithThePreferredModelOnly() async throws {
        let preferences = try makeUserPreferences()
        #expect(preferences.routingMode == .userDefault, "Nothing was picked")
        #expect(RoutingMode.allCases.first == .userDefault, "Settings lists it first")

        let cloud = cloud([.failure(.network)])
        let local = local([.text("never")])
        let configuration = RoutingConfiguration(mode: preferences.routingMode, defaultProviderID: "cloud")

        let events = try await run([cloud, local], config: configuration)

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .network)
        #expect(local.requests.isEmpty, "The turn stopped instead of switching")
    }

    // MARK: Stopping

    @Test(.spec("model-routing/offline-cloud-default-stops-the-turn"))
    func offlineCloudDefaultStopsTheTurn() async throws {
        let cloud = cloud([.failure(.network)])
        let local = local([.text("never")])

        let events = try await run([cloud, local], config: preferCloud)

        let stop = try #require(events.outcome?.stop)
        #expect(stop.providerID == "cloud")
        #expect(stop.reason == .network)
        #expect(stop.offer?.id == "on-device", "Retry is the same provider, and the offer is on-device")
        #expect(local.requests.isEmpty, "The on-device model is not asked")
    }

    @Test(.spec("model-routing/unavailable-on-device-model-offers-chatgpt"))
    func unavailableOnDeviceModelOffersTheCloud() async throws {
        let chatGPT = MockProvider(
            id: "chatgpt", displayName: "ChatGPT", capabilities: .mock(isOnDevice: false), responses: [.text("never")])
        let local = local([.text("never")], .unavailable(.turnedOffByUser))

        let events = try await run([local, chatGPT], config: RoutingConfiguration())

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .unavailable(.turnedOffByUser))
        #expect(stop.offer == ProviderOffer(id: "chatgpt", displayName: "ChatGPT", isOnDevice: false))
        #expect(chatGPT.requests.isEmpty, "Nothing is sent to the cloud until the user chooses it")
        #expect(local.requests.isEmpty)
    }

    @Test(
        .spec("model-routing/failure-mid-answer-keeps-the-streamed-text"),
        arguments: [RoutingMode.userDefault, .fallbackChain])
    func failureMidAnswerKeepsTheStreamedText(mode: RoutingMode) async throws {
        let cloud = cloud([MockResponse(steps: [.text("Half an ans"), .fail(.network)])])
        let local = local([.text("never")])

        let events = try await run(
            [cloud, local], config: RoutingConfiguration(mode: mode, defaultProviderID: "cloud"))

        #expect(events.text == "Half an ans", "The streamed text stays")
        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .network)
        #expect(local.requests.isEmpty, "An answer never mixes text from two providers")
        let checkpoint = try #require(events.outcome?.stopCheckpoint)
        #expect(checkpoint.messages.last?.content == "Half an ans", "The checkpoint keeps it")
    }

    @Test("a plan limit stops the turn and offers the on-device provider")
    func planLimitReachedStopsTheTurn() async throws {
        let cloud = cloud([.failure(.unavailable(.usageLimitReached))])
        let local = local([.text("never")])

        let events = try await run([cloud, local], config: preferCloud)

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .unavailable(.usageLimitReached))
        #expect(stop.offer?.id == "on-device")
        #expect(local.requests.isEmpty, "The on-device model is not asked")
    }

    @Test("a rejected model stops with modelNotOffered, with the usual offer")
    func rejectedModelStops() async throws {
        let cloud = cloud([.failure(.unavailable(.modelNotOffered))])
        let local = local([.text("never")])

        let events = try await run([cloud, local], config: preferCloud)

        #expect(events.outcome?.stop?.reason == .modelNotOffered)
        #expect(events.outcome?.stop?.offer?.id == "on-device")
    }

    @Test("a rate limit stops the turn in every mode")
    func rateLimitStopsInEveryMode() async throws {
        for configuration in [preferCloud, switching] {
            let cloud = cloud([.failure(.rateLimited)])
            let local = local([.text("never")])

            let events = try await run([cloud, local], config: configuration)

            #expect(events.outcome?.stop?.reason == .rateLimited)
            #expect(local.requests.isEmpty)
        }
    }

    @Test(.spec("providers/a-declined-turn-offers-another-model"))
    func declinedStopsAndOffersAnotherModel() async throws {
        let local = local([.failure(.declined)])
        let cloud = cloud([.text("never")])
        let config = RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "on-device")

        let events = try await run([local, cloud], config: config)

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .declined)
        #expect(stop.offer?.id == "cloud", "Another available model is offered")
        #expect(stop.message == StopMessage.declined(withImages: false))
        #expect(!stop.involvesImages)
        #expect(cloud.requests.isEmpty, "Nothing is sent to the cloud until the user chooses it")
    }

    @Test(
        "a declined turn offers no cloud model when its data must stay on the device",
        .spec("providers/a-declined-turn-respects-data-and-images"))
    func declinedOffersNoCloudForPrivateData() {
        let onDevice = routingStatus("local", onDevice: true)
        let cloud = routingStatus("cloud", onDevice: false)
        let stop = ModelRoutingPolicy.stop(
            for: onDevice, reason: .declined, configuration: RoutingConfiguration(mode: .fallbackChain),
            providers: [onDevice, cloud], cloudAllowed: false)
        #expect(stop.reason == .declined)
        #expect(stop.offer == nil)
    }

    @Test(
        "a declined turn with images offers only a model that reads them",
        .spec("providers/a-declined-turn-respects-data-and-images"))
    func declinedOffersOnlyAnImageModel() {
        let onDevice = routingStatus("local", onDevice: true)
        let blind = routingStatus("blind", onDevice: false)
        let sighted = ProviderStatus(
            id: "sighted", displayName: "Sighted", isOnDevice: false, availability: .available, supportsVision: true,
            maxImagesPerMessage: 4)
        let configuration = RoutingConfiguration(mode: .fallbackChain)
        let noOffer = ModelRoutingPolicy.stop(
            for: onDevice, reason: .declined, configuration: configuration, providers: [onDevice, blind],
            cloudAllowed: true, imageCount: 1)
        #expect(noOffer.offer == nil)
        let offered = ModelRoutingPolicy.stop(
            for: onDevice, reason: .declined, configuration: configuration, providers: [onDevice, blind, sighted],
            cloudAllowed: true, imageCount: 1)
        #expect(offered.offer?.id == "sighted")
    }

    @Test("errors that aren't about reaching the provider still fail the turn")
    func otherErrorsFailTheTurn() async throws {
        let cloud = cloud([.failure(.unknown)])
        await #expect(throws: ProviderError.unknown) { try await run([cloud, local()], config: preferCloud) }
    }
}
