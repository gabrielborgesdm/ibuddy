import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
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

    @Test("the default provider goes first, then on-device, then the others in Settings order")
    func fallbackChainOrder() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(defaultProviderID: "other"), providers: [cloud, other, local],
            cloudAllowed: true)
        #expect(ids(decision) == ["other", "local", "cloud"])
    }

    @Test("with no default, on-device goes first")
    func noDefaultStartsOnDevice() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(), providers: [cloud, other, local], cloudAllowed: true)
        #expect(ids(decision) == ["local", "cloud", "other"])
    }

    @Test("a default that is no longer configured is ignored")
    func unknownDefaultIsIgnored() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(defaultProviderID: "gone"), providers: [cloud, local],
            cloudAllowed: true)
        #expect(ids(decision) == ["local", "cloud"])
    }

    @Test("unavailable providers are left out")
    func unavailableAreLeftOut() {
        let down = status("cloud", onDevice: false, .unavailable(.missingConfiguration))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(defaultProviderID: "cloud"), providers: [down, local],
            cloudAllowed: true)
        #expect(ids(decision) == ["local"])
    }

    @Test("userDefault mode uses only the default provider")
    func userDefaultMode() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"),
            providers: [cloud, local], cloudAllowed: true)
        #expect(ids(decision) == ["cloud"])
    }

    @Test("on-device only never includes a cloud provider, whatever the default")
    func onDeviceOnlyMode() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .onDeviceOnly, defaultProviderID: "cloud"),
            providers: [cloud, local], cloudAllowed: true)
        #expect(ids(decision) == ["local"])
    }

    @Test("restricted data leaves only on-device providers")
    func restrictedDataIsOnDeviceOnly() {
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(defaultProviderID: "cloud"), providers: [cloud, local],
            cloudAllowed: false)
        #expect(ids(decision) == ["local"])
    }

    @Test("no available provider fails with every reason")
    func noneAvailable() {
        let down = status("cloud", onDevice: false, .unavailable(.missingConfiguration))
        let off = status("local", onDevice: true, .unavailable(.turnedOffByUser))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(), providers: [down, off], cloudAllowed: true)
        guard case .fail(.noProviderAvailable(let issues)) = decision else {
            Issue.record("Expected a failure, got \(decision)")
            return
        }
        #expect(Set(issues.map(\.reason)) == [.missingConfiguration, .turnedOffByUser])
    }

    @Test("on-device only with the model unavailable fails with its reason")
    func onDeviceOnlyUnavailable() {
        let off = status("local", onDevice: true, .unavailable(.modelNotReady))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .onDeviceOnly), providers: [cloud, off], cloudAllowed: true)
        #expect(
            decision == .fail(.onDeviceOnlyUnavailable([.init(providerName: "Local", reason: .modelNotReady)])))
    }

    @Test("restricted data with no on-device model fails")
    func restrictedWithoutOnDevice() {
        let off = status("local", onDevice: true, .unavailable(.deviceNotEligible))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(), providers: [cloud, off], cloudAllowed: false)
        #expect(
            decision == .fail(.dataCannotLeaveDevice([.init(providerName: "Local", reason: .deviceNotEligible)])))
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

    private func run(
        _ providers: [MockProvider], config: RoutingConfiguration = RoutingConfiguration(),
        tools: [any AssistantTool] = []
    ) async throws -> [TurnEvent] {
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), providers: providers, routing: { config })
        return try await orchestrator.run(TurnRequest(messages: [.user("hello")])).collectAll()
    }

    // MARK: Choosing

    @Test(.spec("model-routing/default-provider-is-used"))
    func defaultProviderIsUsed() async throws {
        let cloud = cloud([.text("From the cloud.")])
        let local = local([.text("From the device.")])

        let events = try await run([local, cloud], config: RoutingConfiguration(defaultProviderID: "cloud"))

        #expect(events.text == "From the cloud.")
        #expect(events.providerChanges == ["cloud"], "The user is told which provider answered")
        #expect(local.requests.isEmpty)
    }

    @Test(.spec("model-routing/no-default-chosen"))
    func noDefaultChosen() async throws {
        let cloud = cloud([.text("From the cloud.")])
        let local = local([.text("From the device.")])

        let events = try await run([cloud, local])

        #expect(events.text == "From the device.")
        #expect(events.providerChanges == ["on-device"])
        #expect(cloud.requests.isEmpty)
    }

    // MARK: Falling back

    @Test(.spec("model-routing/cloud-fails-on-device-answers"))
    func cloudFailsOnDeviceAnswers() async throws {
        let cloud = cloud([.failure(.network)])
        let local = local([.text("Offline answer.")])

        let events = try await run([cloud, local], config: RoutingConfiguration(defaultProviderID: "cloud"))

        #expect(events.text == "Offline answer.")
        #expect(events.providerChanges.last == "on-device", "The answer indicates it came from the on-device model")
        #expect(events.providerChanges == ["cloud", "on-device"])
        #expect(events.outcome?.isCompleted == true)
    }

    @Test("an unavailable default is skipped without being contacted")
    func unavailableDefaultIsSkipped() async throws {
        let cloud = cloud([.text("never")], .unavailable(.missingConfiguration))
        let local = local([.text("On device.")])

        let events = try await run([cloud, local], config: RoutingConfiguration(defaultProviderID: "cloud"))

        #expect(events.text == "On device.")
        #expect(cloud.requests.isEmpty)
        #expect(events.providerChanges == ["on-device"])
    }

    @Test("fallback never happens once the first provider has produced output")
    func noFallbackAfterOutput() async throws {
        let cloud = cloud([MockResponse(steps: [.text("Half an ans"), .fail(.network)])])
        let local = local([.text("never")])

        await #expect(throws: ProviderError.network) {
            try await run([cloud, local], config: RoutingConfiguration(defaultProviderID: "cloud"))
        }
        #expect(local.requests.isEmpty, "An answer never mixes text from two providers")
    }

    @Test("a turn is retried once, not on every provider")
    func retriedOnce() async throws {
        let first = cloud([.failure(.network)])
        let second = MockProvider(
            id: "second", capabilities: .mock(isOnDevice: false), responses: [.failure(.network)])
        let third = MockProvider(id: "third", capabilities: .mock(isOnDevice: false), responses: [.text("never")])

        await #expect(throws: ProviderError.network) {
            try await run([first, second, third], config: RoutingConfiguration(defaultProviderID: "cloud"))
        }
        #expect(third.requests.isEmpty)
    }

    @Test("errors other than network and availability don't fall back")
    func otherErrorsDoNotFallBack() async throws {
        let cloud = cloud([.failure(.rateLimited)])
        let local = local([.text("never")])
        await #expect(throws: ProviderError.rateLimited) {
            try await run([cloud, local], config: RoutingConfiguration(defaultProviderID: "cloud"))
        }
        #expect(local.requests.isEmpty)
    }

    @Test("userDefault mode doesn't fall back")
    func userDefaultModeDoesNotFallBack() async throws {
        let cloud = cloud([.failure(.network)])
        let local = local([.text("never")])
        await #expect(throws: ProviderError.network) {
            try await run(
                [cloud, local], config: RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud"))
        }
        #expect(local.requests.isEmpty)
    }

    @Test(.spec("model-routing/no-provider-can-serve"))
    func noProviderCanServe() async throws {
        let cloud = cloud([], .unavailable(.missingConfiguration))
        let local = local([], .unavailable(.turnedOffByUser))

        let failure = try await captureFailure { try await run([cloud, local]) }

        guard case .noProviderAvailable(let issues) = failure else {
            Issue.record("Expected noProviderAvailable, got \(String(describing: failure))")
            return
        }
        #expect(issues.map(\.providerName).sorted() == ["Cloud", "On-device"])
        #expect(failure?.userMessage.contains(UnavailableReason.turnedOffByUser.userMessage) == true)
        #expect(cloud.requests.isEmpty && local.requests.isEmpty)
    }

    @Test(.spec("model-routing/on-device-only-with-model-unavailable"))
    func onDeviceOnlyWithModelUnavailable() async throws {
        let cloud = cloud([.text("never")])
        let local = local([], .unavailable(.modelNotReady))

        let failure = try await captureFailure {
            try await run([cloud, local], config: RoutingConfiguration(mode: .onDeviceOnly))
        }

        #expect(failure == .onDeviceOnlyUnavailable([.init(providerName: "On-device", reason: .modelNotReady)]))
        #expect(cloud.requests.isEmpty, "No cloud provider is contacted")
        #expect(failure?.userMessage.contains(UnavailableReason.modelNotReady.userMessage) == true)
    }

    // MARK: Restricted data

    private func restrictedTool() -> FakeTool {
        FakeTool(name: "secret") { [secret] _, _ in ToolOutput(forModel: .string(secret), cloudAllowed: false) }
    }

    @Test(.spec("model-routing/restricted-tool-result-arrives-mid-turn"))
    func restrictedToolResultArrivesMidTurn() async throws {
        let cloud = cloud([.toolCall(name: "secret", arguments: .object([:])), .text("never from the cloud")])
        let local = local([.text("Answer from the device.")])

        let events = try await run(
            [cloud, local], config: RoutingConfiguration(defaultProviderID: "cloud"), tools: [restrictedTool()])

        #expect(cloud.requests.count == 1, "The cloud provider is not asked again")
        let leaked = cloud.requests.flatMap(\.messages).contains { $0.content.contains(secret) }
        #expect(!leaked, "The result is never sent to the cloud provider")
        #expect(local.requests.count == 1)
        #expect(local.requests.first?.messages.contains { $0.content.contains(secret) } == true)
        #expect(events.text == "Answer from the device.", "The turn continues on-device")
        #expect(events.providerChanges == ["cloud", "on-device"])
        #expect(events.outcome?.isCompleted == true)
    }

    @Test(.spec("model-routing/restricted-data-with-no-on-device-model"))
    func restrictedDataWithNoOnDeviceModel() async throws {
        let cloud = cloud([.toolCall(name: "secret", arguments: .object([:])), .text("never")])
        let local = local([.text("never")], .unavailable(.deviceNotEligible))

        let failure = try await captureFailure {
            try await run(
                [cloud, local], config: RoutingConfiguration(defaultProviderID: "cloud"), tools: [restrictedTool()])
        }

        guard case .dataCannotLeaveDevice = failure else {
            Issue.record("Expected dataCannotLeaveDevice, got \(String(describing: failure))")
            return
        }
        let leaked = cloud.requests.flatMap(\.messages).contains { $0.content.contains(secret) }
        #expect(!leaked, "The data was not sent to the cloud")
        #expect(failure?.userMessage.contains("can't leave your device") == true)
    }

    @Test("a turn that stays unrestricted stays with the provider it started on")
    func unrestrictedTurnStaysPut() async throws {
        let plain = FakeTool(name: "plain") { _, _ in ToolOutput(forModel: .string("fine")) }
        let cloud = cloud([.toolCall(name: "plain", arguments: .object([:])), .text("Still the cloud.")])
        let local = local([.text("never")])

        let events = try await run(
            [cloud, local], config: RoutingConfiguration(defaultProviderID: "cloud"), tools: [plain])

        #expect(events.text == "Still the cloud.")
        #expect(events.providerChanges == ["cloud"])
        #expect(local.requests.isEmpty)
    }

    @Test("every provider that served part of the turn is told it is over")
    func everyUsedProviderIsFinished() async throws {
        let cloud = cloud([.toolCall(name: "secret", arguments: .object([:]))])
        let local = local([.text("done")])
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([restrictedTool()]), providers: [cloud, local],
            routing: { RoutingConfiguration(defaultProviderID: "cloud") })
        let turn = TurnRequest(messages: [.user("hello")])

        _ = try await orchestrator.run(turn).collectAll()

        #expect(cloud.finishedTurns == [turn.turnID])
        #expect(local.finishedTurns == [turn.turnID])
    }

    private func captureFailure(_ body: () async throws -> some Any) async throws -> RoutingFailure? {
        do {
            _ = try await body()
            return nil
        } catch let failure as RoutingFailure {
            return failure
        }
    }
}
