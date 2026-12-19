import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

private func status(
    _ id: String, onDevice: Bool, _ availability: ProviderAvailability = .available
) -> ProviderStatus {
    ProviderStatus(id: ProviderID(id), displayName: id.capitalized, isOnDevice: onDevice, availability: availability)
}

@Suite("ModelRoutingPolicy (function)")
struct ModelRoutingPolicyTests {
    private let cloud = status("cloud", onDevice: false)
    private let other = status("other", onDevice: false)
    private let local = status("local", onDevice: true)

    private func ids(_ decision: RoutingDecision) -> [String]? {
        if case .serve(let ids) = decision { ids.map(\.rawValue) } else { nil }
    }

    private func stop(_ decision: RoutingDecision) -> ProviderStop? {
        if case .stop(let stop) = decision { stop } else { nil }
    }

    @Test("the default provider goes first, then on-device, then the others in Settings order")
    func fallbackChainOrder() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "other"),
            providers: [cloud, other, local], cloudAllowed: true)
        #expect(ids(decision) == ["other", "local", "cloud"])
    }

    @Test("with no default, on-device goes first")
    func noDefaultStartsOnDevice() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .fallbackChain), providers: [cloud, other, local],
            cloudAllowed: true)
        #expect(ids(decision) == ["local", "cloud", "other"])
    }

    @Test("a default that is no longer configured is ignored")
    func unknownDefaultIsIgnored() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "gone"),
            providers: [cloud, local], cloudAllowed: true)
        #expect(ids(decision) == ["local", "cloud"])
    }

    @Test("unavailable providers are left out of the switching mode")
    func unavailableAreLeftOut() {
        let down = status("cloud", onDevice: false, .unavailable(.missingConfiguration))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "cloud"),
            providers: [down, local], cloudAllowed: true)
        #expect(ids(decision) == ["local"])
    }

    @Test("userDefault mode uses only the default provider")
    func userDefaultMode() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"),
            providers: [cloud, local], cloudAllowed: true)
        #expect(ids(decision) == ["cloud"])
    }

    @Test("userDefault mode with no default uses the on-device provider, or the first one when there is none")
    func userDefaultWithNoDefault() {
        let configuration = RoutingConfiguration(mode: .userDefault)
        #expect(
            ids(ModelRoutingPolicy.decide(configuration: configuration, providers: [cloud, local], cloudAllowed: true))
                == ["local"])
        #expect(
            ids(ModelRoutingPolicy.decide(configuration: configuration, providers: [cloud, other], cloudAllowed: true))
                == ["cloud"])
    }

    @Test("on-device only never includes a cloud provider, whatever the default")
    func onDeviceOnlyMode() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .onDeviceOnly, defaultProviderID: "cloud"),
            providers: [cloud, local], cloudAllowed: true)
        #expect(ids(decision) == ["local"])
    }

    @Test("restricted data leaves only on-device providers in the switching mode")
    func restrictedDataIsOnDeviceOnly() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "cloud"),
            providers: [cloud, local], cloudAllowed: false)
        #expect(ids(decision) == ["local"])
    }

    @Test("restricted data with a cloud default stops and offers the on-device provider")
    func restrictedDataStopsWithACloudDefault() throws {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"),
            providers: [cloud, local], cloudAllowed: false)
        let stop = try #require(stop(decision))
        #expect(stop.reason == .dataMustStayOnDevice)
        #expect(stop.providerID == "cloud")
        #expect(stop.offer?.id == "local")
        #expect(stop.offer?.isOnDevice == true)
    }

    @Test("an unavailable default stops and offers the next available provider in the switching order")
    func unavailableDefaultOffersTheNext() throws {
        let down = status("cloud", onDevice: false, .unavailable(.signedOut))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"),
            providers: [down, other, local], cloudAllowed: true)
        let stop = try #require(stop(decision))
        #expect(stop.reason == .unavailable(.signedOut))
        #expect(stop.offer?.id == "local", "On-device comes before the other cloud providers")
        #expect(stop.issues.isEmpty, "With an offer, there is nothing more to list")
    }

    @Test("with no available provider the stop has no offer, and names every provider's reason")
    func noneAvailable() throws {
        let down = status("cloud", onDevice: false, .unavailable(.missingConfiguration))
        let off = status("local", onDevice: true, .unavailable(.turnedOffByUser))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .fallbackChain), providers: [down, off], cloudAllowed: true)
        let stop = try #require(stop(decision))
        #expect(stop.reason == .unavailable(.turnedOffByUser), "The provider the mode would have used first")
        #expect(stop.offer == nil)
        #expect(stop.issues == [.init(providerName: "Cloud", reason: .missingConfiguration)])
    }

    @Test("on-device only with the model unavailable stops with its reason and no offer")
    func onDeviceOnlyUnavailable() throws {
        let off = status("local", onDevice: true, .unavailable(.modelNotReady))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .onDeviceOnly), providers: [cloud, off], cloudAllowed: true)
        let stop = try #require(stop(decision))
        #expect(stop.reason == .unavailable(.modelNotReady))
        #expect(stop.offer == nil, "On-device only never offers the cloud")
        #expect(stop.issues.isEmpty, "A cloud provider isn't a reason on-device only can't serve")
    }

    @Test("restricted data with no on-device model stops with no offer")
    func restrictedWithoutOnDevice() throws {
        let off = status("local", onDevice: true, .unavailable(.deviceNotEligible))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .fallbackChain), providers: [cloud, off], cloudAllowed: false)
        let stop = try #require(stop(decision))
        #expect(stop.reason == .unavailable(.deviceNotEligible))
        #expect(stop.offer == nil)
    }

    @Test("a conversation that stays on-device is routed like on-device only, whatever the mode")
    func staysOnDeviceRoutesOnDevice() throws {
        var configuration = RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud")
        configuration.staysOnDevice = true
        #expect(
            ids(ModelRoutingPolicy.decide(configuration: configuration, providers: [cloud, local], cloudAllowed: true))
                == ["local"])

        let off = status("local", onDevice: true, .unavailable(.turnedOffByUser))
        let stop = try #require(
            stop(ModelRoutingPolicy.decide(configuration: configuration, providers: [cloud, off], cloudAllowed: true)))
        #expect(stop.offer == nil, "It never offers the cloud")
    }

    @Test("a stop is saved and read back with its reason, offer and issues")
    func stopRoundTrips() throws {
        let reasons: [StopReason] =
            UnavailableReason.allCases.map { .unavailable($0) } + [
                .network, .rateLimited, .modelNotOffered, .dataMustStayOnDevice,
            ]
        for reason in reasons {
            let stop = ProviderStop(
                providerID: "cloud", providerName: "Cloud", reason: reason,
                offer: ProviderOffer(id: "local", displayName: "Local", isOnDevice: true),
                issues: [.init(providerName: "Other", reason: .signedOut)])
            let stored = stop.stored(retired: true)
            #expect(stored.retired)
            #expect(stored.offeredProviderID == "local")
            #expect(ProviderStop(stored: stored) == stop, "\(reason) survives being saved")
        }
        #expect(ProviderStop(stored: StoredStop(reason: "not json")) == nil)
    }

    @Test("the failure message names each provider and why")
    func failureMessage() {
        let failure = RoutingFailure.noProviderAvailable([
            .init(providerName: "Cloud", reason: .missingConfiguration),
            .init(providerName: "Local", reason: .turnedOffByUser),
        ])
        #expect(failure.userMessage.contains("Cloud"))
        #expect(failure.userMessage.contains("Local"))
        #expect(failure.userMessage.contains(UnavailableReason.turnedOffByUser.userMessage))
    }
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

    @Test("errors that aren't about reaching the provider still fail the turn")
    func otherErrorsFailTheTurn() async throws {
        let cloud = cloud([.failure(.unknown)])
        await #expect(throws: ProviderError.unknown) { try await run([cloud, local()], config: preferCloud) }
    }
}
