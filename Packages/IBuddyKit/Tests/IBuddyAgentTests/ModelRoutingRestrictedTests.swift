import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

@Suite("Model routing (restricted data and continuing)")
struct ModelRoutingRestrictedTests {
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

    // MARK: Restricted data

    private func restrictedTool() -> FakeTool {
        FakeTool(name: "secret") { [secret] _, _ in ToolOutput(forModel: .string(secret), cloudAllowed: false) }
    }

    @Test(.spec("model-routing/restricted-context-with-a-cloud-default"))
    func restrictedContextWithACloudDefault() async throws {
        let cloud = cloud([.text("never")])
        let local = local([.text("never")])
        let restricted = ChatMessage.user("My diary says \(secret)").labelled(
            by: EffectivePolicy(trust: .trusted, cloudAllowed: false, restrictedBy: "test.plugin"))

        let events = try await run([cloud, local], config: preferCloud, messages: [restricted])

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .dataMustStayOnDevice)
        #expect(stop.offer?.id == "on-device")
        #expect(cloud.requests.isEmpty, "No request is made to the cloud provider")
        #expect(local.requests.isEmpty)
    }

    @Test(.spec("model-routing/restricted-tool-result-arrives-mid-turn"))
    func restrictedToolResultArrivesMidTurn() async throws {
        let cloud = cloud([.toolCall(name: "secret", arguments: .object([:])), .text("never from the cloud")])
        let local = local([.text("never")])

        let events = try await run([cloud, local], config: preferCloud, tools: [restrictedTool()])

        #expect(cloud.requests.count == 1, "The cloud provider is not asked again")
        let leaked = cloud.requests.flatMap(\.messages).contains { $0.content.contains(secret) }
        #expect(!leaked, "The result is never sent to the cloud provider")
        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .dataMustStayOnDevice)
        #expect(stop.offer?.id == "on-device")
        #expect(local.requests.isEmpty, "The device answers only once the user chooses it")
        let checkpoint = try #require(events.outcome?.stopCheckpoint)
        #expect(checkpoint.messages.contains { $0.content.contains(secret) }, "The checkpoint keeps the result")
    }

    @Test(.spec("model-routing/restricted-tool-result-in-the-switching-mode"))
    func restrictedToolResultInTheSwitchingMode() async throws {
        let cloud = cloud([.toolCall(name: "secret", arguments: .object([:])), .text("never from the cloud")])
        let local = local([.text("Answer from the device.")])

        let events = try await run([cloud, local], config: switching, tools: [restrictedTool()])

        #expect(cloud.requests.count == 1, "The cloud provider is not asked again")
        let leaked = cloud.requests.flatMap(\.messages).contains { $0.content.contains(secret) }
        #expect(!leaked, "The result is never sent to the cloud provider")
        #expect(local.requests.count == 1)
        #expect(local.requests.first?.messages.contains { $0.content.contains(secret) } == true)
        #expect(events.text == "Answer from the device.", "The turn continues on-device")
        #expect(events.providerChanges == ["cloud", "on-device"])
        #expect(events.outcome?.isCompleted == true)
        #expect(
            events.filter { if case .conversationStaysOnDevice = $0 { true } else { false } }.count == 1,
            "The conversation is told to stay on-device, once")
    }

    @Test(.spec("model-routing/restricted-data-with-no-on-device-model"))
    func restrictedDataWithNoOnDeviceModel() async throws {
        let cloud = cloud([.toolCall(name: "secret", arguments: .object([:])), .text("never")])
        let local = local([.text("never")], .unavailable(.deviceNotEligible))

        let events = try await run([cloud, local], config: switching, tools: [restrictedTool()])

        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .dataMustStayOnDevice)
        #expect(stop.offer == nil, "There is no provider to offer")
        #expect(stop.issues == [.init(providerName: "On-device", reason: .deviceNotEligible)])
        let leaked = cloud.requests.flatMap(\.messages).contains { $0.content.contains(secret) }
        #expect(!leaked, "The data was not sent to the cloud")
        #expect(stop.message == StopMessage.dataMustStayOnDevice)
    }

    @Test("a turn that stays unrestricted stays with the provider it started on")
    func unrestrictedTurnStaysPut() async throws {
        let plain = FakeTool(name: "plain") { _, _ in ToolOutput(forModel: .string("fine")) }
        let cloud = cloud([.toolCall(name: "plain", arguments: .object([:])), .text("Still the cloud.")])
        let local = local([.text("never")])

        let events = try await run([cloud, local], config: switching, tools: [plain])

        #expect(events.text == "Still the cloud.")
        #expect(events.providerChanges == ["cloud"])
        #expect(local.requests.isEmpty)
    }

    @Test("every provider that served part of the turn is told it is over")
    func everyUsedProviderIsFinished() async throws {
        let cloud = cloud([.toolCall(name: "secret", arguments: .object([:]))])
        let local = local([.text("done")])
        let configuration = switching
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([restrictedTool()]), providers: [cloud, local], routing: { configuration })
        let turn = TurnRequest(messages: [.user("hello")])

        _ = try await orchestrator.run(turn).collectAll()

        #expect(cloud.finishedTurns == [turn.turnID])
        #expect(local.finishedTurns == [turn.turnID])
    }

    // MARK: Continuing with a provider

    @Test("a turn asked to use a provider uses it, whatever the routing says")
    func requestedProviderBypassesRouting() async throws {
        let cloud = cloud([.text("never")])
        let local = local([.text("From the device.")])
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([]), providers: [cloud, local],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud") })

        let events = try await orchestrator.run(TurnRequest(messages: [.user("hello")], provider: "on-device"))
            .collectAll()

        #expect(events.text == "From the device.")
        #expect(cloud.requests.isEmpty)
    }

    @Test("a cloud provider is refused for restricted content even when asked for")
    func requestedCloudProviderIsRefusedForRestrictedContent() async throws {
        let cloud = cloud([.text("never")])
        let local = local([.text("never")])
        let restricted = ChatMessage.user("My diary says \(secret)").labelled(
            by: EffectivePolicy(trust: .trusted, cloudAllowed: false, restrictedBy: "test.plugin"))
        let orchestrator = makeOrchestrator(catalog: makeCatalog([]), providers: [cloud, local])

        let events = try await orchestrator.run(TurnRequest(messages: [restricted], provider: "cloud")).collectAll()

        #expect(events.outcome?.stop?.reason == .dataMustStayOnDevice)
        #expect(cloud.requests.isEmpty, "Not even a provider the user picked gets restricted content")
    }

    @Test("a cloud provider asked for in a conversation that stays on the device is refused")
    func requestedCloudProviderIsRefusedWhenTheConversationStaysOnDevice() async throws {
        let cloud = cloud([.text("never")])
        let local = local([.text("never")])
        let orchestrator = makeOrchestrator(catalog: makeCatalog([]), providers: [cloud, local])

        let events = try await orchestrator.run(
            TurnRequest(messages: [.user("hello")], provider: "cloud", staysOnDevice: true)
        )
        .collectAll()

        #expect(events.outcome?.stop?.reason == .dataMustStayOnDevice)
        #expect(cloud.requests.isEmpty, "A conversation marked to stay on the device never reaches the cloud")
    }

    @Test("a cloud provider that isn't set up stops with its own reason, not \"model not offered\"")
    func missingConfigurationIsNotAModelThatIsNotOffered() async throws {
        let cloud = cloud([.failure(.unavailable(.missingConfiguration))])
        let local = local([.text("never")])

        let events = try await run([cloud, local], config: preferCloud)

        #expect(events.outcome?.stop?.reason == .unavailable(.missingConfiguration))
    }

    @Test("a provider that was asked for and can't serve stops the turn again")
    func requestedProviderThatCannotServe() async throws {
        let cloud = cloud([.text("never")])
        let local = local([.text("never")], .unavailable(.modelNotReady))
        let orchestrator = makeOrchestrator(catalog: makeCatalog([]), providers: [cloud, local])

        let events = try await orchestrator.run(TurnRequest(messages: [.user("hello")], provider: "on-device"))
            .collectAll()

        #expect(events.outcome?.stop?.reason == .unavailable(.modelNotReady))
        #expect(events.outcome?.stop?.offer?.id == "cloud")
    }

    // MARK: Switching mode

    @Test(.spec("model-routing/cloud-fails-on-device-answers"))
    func cloudFailsOnDeviceAnswers() async throws {
        let cloud = cloud([.failure(.network)])
        let local = local([.text("Offline answer.")])

        let events = try await run([cloud, local], config: switching)

        #expect(events.text == "Offline answer.")
        #expect(events.providerChanges.last == "on-device", "The answer indicates it came from the on-device model")
        #expect(events.providerChanges == ["cloud", "on-device"])
        #expect(events.outcome?.isCompleted == true)
    }

    @Test("an unavailable default is skipped without being contacted in the switching mode")
    func unavailableDefaultIsSkipped() async throws {
        let cloud = cloud([.text("never")], .unavailable(.missingConfiguration))
        let local = local([.text("On device.")])

        let events = try await run([cloud, local], config: switching)

        #expect(events.text == "On device.")
        #expect(cloud.requests.isEmpty)
        #expect(events.providerChanges == ["on-device"])
    }

    @Test("a turn in the switching mode is retried once, not on every provider")
    func retriedOnce() async throws {
        let first = cloud([.failure(.network)])
        let second = MockProvider(
            id: "second", capabilities: .mock(isOnDevice: false), responses: [.failure(.network)])
        let third = MockProvider(id: "third", capabilities: .mock(isOnDevice: false), responses: [.text("never")])

        let events = try await run([first, second, third], config: switching)

        #expect(events.outcome?.stop?.providerID == "second", "The turn stops on the second provider's failure")
        #expect(third.requests.isEmpty)
    }
}
