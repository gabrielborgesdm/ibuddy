import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

@Suite("ModelRoutingPolicy (function)")
struct ModelRoutingPolicyTests {
    private let cloud = routingStatus("cloud", onDevice: false)
    private let other = routingStatus("other", onDevice: false)
    private let local = routingStatus("local", onDevice: true)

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
        let down = routingStatus("cloud", onDevice: false, .unavailable(.missingConfiguration))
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
        let down = routingStatus("cloud", onDevice: false, .unavailable(.signedOut))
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
        let down = routingStatus("cloud", onDevice: false, .unavailable(.missingConfiguration))
        let off = routingStatus("local", onDevice: true, .unavailable(.turnedOffByUser))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .fallbackChain), providers: [down, off], cloudAllowed: true)
        let stop = try #require(stop(decision))
        #expect(stop.reason == .unavailable(.turnedOffByUser), "The provider the mode would have used first")
        #expect(stop.offer == nil)
        #expect(stop.issues == [.init(providerName: "Cloud", reason: .missingConfiguration)])
    }

    @Test("on-device only with the model unavailable stops with its reason and no offer")
    func onDeviceOnlyUnavailable() throws {
        let off = routingStatus("local", onDevice: true, .unavailable(.modelNotReady))
        let decision = ModelRoutingPolicy.decide(
            configuration: RoutingConfiguration(mode: .onDeviceOnly), providers: [cloud, off], cloudAllowed: true)
        let stop = try #require(stop(decision))
        #expect(stop.reason == .unavailable(.modelNotReady))
        #expect(stop.offer == nil, "On-device only never offers the cloud")
        #expect(stop.issues.isEmpty, "A cloud provider isn't a reason on-device only can't serve")
    }

    @Test("restricted data with no on-device model stops with no offer")
    func restrictedWithoutOnDevice() throws {
        let off = routingStatus("local", onDevice: true, .unavailable(.deviceNotEligible))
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

        let off = routingStatus("local", onDevice: true, .unavailable(.turnedOffByUser))
        let stop = try #require(
            stop(ModelRoutingPolicy.decide(configuration: configuration, providers: [cloud, off], cloudAllowed: true)))
        #expect(stop.offer == nil, "It never offers the cloud")
    }

    @Test("a stop is saved and read back with its reason, offer and issues")
    func stopRoundTrips() throws {
        let reasons: [StopReason] =
            UnavailableReason.allCases.map { .unavailable($0) } + [
                .network, .rateLimited, .declined, .modelNotOffered, .dataMustStayOnDevice,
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
