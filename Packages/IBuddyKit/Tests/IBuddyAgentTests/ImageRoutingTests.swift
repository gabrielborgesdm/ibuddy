import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

private func status(
    _ id: String, onDevice: Bool, vision: Bool = false, maxImages: Int? = nil,
    _ availability: ProviderAvailability = .available
) -> ProviderStatus {
    ProviderStatus(
        id: ProviderID(id), displayName: id.capitalized, isOnDevice: onDevice, availability: availability,
        supportsVision: vision, maxImagesPerMessage: vision ? (maxImages ?? 100) : nil, contextWindow: 8_192)
}

@Suite("Routing a message with images (function)")
struct ImageRoutingFunctionTests {
    private let local = status("local", onDevice: true)
    private let cloud = status("cloud", onDevice: false, vision: true)

    private func stop(_ decision: RoutingDecision) -> ProviderStop? {
        if case .stop(let stop) = decision { stop } else { nil }
    }

    @Test(.spec("model-routing/only-models-that-can-read-images-are-offered"))
    func onlyModelsThatCanReadAreOffered() {
        let limited = status("cloud", onDevice: false, vision: true, .unavailable(.usageLimitReached))
        let configuration = RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud")

        // On-device can't read images: nothing is offered.
        var decision = ModelRoutingPolicy.decide(
            configuration: configuration, providers: [limited, local], cloudAllowed: true, imageCount: 1)
        var stopped = try? #require(stop(decision))
        #expect(stopped?.reason == .unavailable(.usageLimitReached))
        #expect(stopped?.offer == nil, "An on-device model that can't see images is never offered")

        // On-device reads images but takes only two: three images get no offer, two do.
        let seeing = status("local", onDevice: true, vision: true, maxImages: 2)
        decision = ModelRoutingPolicy.decide(
            configuration: configuration, providers: [limited, seeing], cloudAllowed: true, imageCount: 3)
        stopped = try? #require(stop(decision))
        #expect(stopped?.offer == nil, "...nor one that can't take that many")
        decision = ModelRoutingPolicy.decide(
            configuration: configuration, providers: [limited, seeing], cloudAllowed: true, imageCount: 2)
        stopped = try? #require(stop(decision))
        #expect(stopped?.offer?.id == "local")
    }

    @Test("a conversation's own model that can't read images stops the turn and offers one that can")
    func modelThatCannotReadStopsWithAnOffer() throws {
        let configuration = RoutingConfiguration(mode: .userDefault, defaultProviderID: "local")

        let stopped = try #require(
            stop(
                ModelRoutingPolicy.decide(
                    configuration: configuration, providers: [local, cloud], cloudAllowed: true, imageCount: 1)))

        #expect(stopped.reason == .cannotReadImages)
        #expect(stopped.providerID == "local" && stopped.offer?.id == "cloud")
        #expect(stopped.message == "Local can't see images.")
    }

    @Test("no available model can read images: the stop says so, with no offer")
    func noModelCanRead() throws {
        let down = status("cloud", onDevice: false, vision: true, .unavailable(.signedOut))
        let configuration = RoutingConfiguration(mode: .userDefault, defaultProviderID: "local")

        let stopped = try #require(
            stop(
                ModelRoutingPolicy.decide(
                    configuration: configuration, providers: [local, down], cloudAllowed: true, imageCount: 1)))

        #expect(stopped.reason == .noModelCanReadImages && stopped.offer == nil)
        #expect(stopped.message == "No model can see images right now.")
    }

    @Test("too many images name how many the model takes, and offer one that takes them")
    func tooManyImages() throws {
        let seeing = status("local", onDevice: true, vision: true, maxImages: 2)
        let configuration = RoutingConfiguration(mode: .userDefault, defaultProviderID: "local")

        let stopped = try #require(
            stop(
                ModelRoutingPolicy.decide(
                    configuration: configuration, providers: [seeing, cloud], cloudAllowed: true, imageCount: 5)))

        #expect(stopped.reason == .tooManyImages(limit: 2))
        #expect(stopped.message == "Local can take up to 2 images in one message.")
        #expect(stopped.offer?.id == "cloud")
    }

    @Test(.spec("model-routing/image-in-a-conversation-that-stays-on-device"))
    func imageInARestrictedConversation() throws {
        let configuration = RoutingConfiguration(mode: .userDefault, defaultProviderID: "local", staysOnDevice: true)

        let stopped = try #require(
            stop(
                ModelRoutingPolicy.decide(
                    configuration: configuration, providers: [local, cloud], cloudAllowed: true, imageCount: 1)))

        #expect(stopped.reason == .cannotReadImages, "The warning names the on-device model, not 'no model'")
        #expect(stopped.message == "Local can't see images.")
        #expect(stopped.offer == nil, "No cloud model is offered")
    }

    @Test("the switching mode skips models that can't take the images")
    func switchingModeSkips() {
        let configuration = RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "local")

        let decision = ModelRoutingPolicy.decide(
            configuration: configuration, providers: [local, cloud], cloudAllowed: true, imageCount: 1)

        #expect(decision == .serve(["cloud"]))
        #expect(
            ModelRoutingPolicy.decide(
                configuration: configuration, providers: [local, cloud], cloudAllowed: true, imageCount: 0)
                == .serve(["local", "cloud"]), "Without images nothing changes")
    }

    @Test("the switching mode with restricted data keeps images on the device and stops")
    func switchingModeRestricted() throws {
        let configuration = RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "local")

        let stopped = try #require(
            stop(
                ModelRoutingPolicy.decide(
                    configuration: configuration, providers: [local, cloud], cloudAllowed: false, imageCount: 1)))

        #expect(stopped.offer == nil)
        #expect(stopped.reason == .cannotReadImages)
    }

    @Test("the preview matches what the decision does, case by case")
    func previewMatchesDecision() {
        let seeing = status("local", onDevice: true, vision: true, maxImages: 2)
        let cases: [PreviewCase] = [
            .init(RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"), [local, cloud], true, 0),
            .init(RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"), [local, cloud], true, 1),
            .init(RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"), [seeing, cloud], true, 5),
            .init(RoutingConfiguration(mode: .userDefault, defaultProviderID: "local"), [seeing, cloud], true, 2),
            .init(RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "local"), [local, cloud], true, 1),
            .init(RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "local"), [local, cloud], false, 1),
            .init(
                RoutingConfiguration(mode: .userDefault, defaultProviderID: "local", staysOnDevice: true),
                [local, cloud], true, 1
            ),
        ]
        for item in cases {
            let (configuration, providers) = (item.configuration, item.providers)
            let (allowed, images) = (item.allowed, item.images)
            let decision = ModelRoutingPolicy.decide(
                configuration: configuration, providers: providers, cloudAllowed: allowed, imageCount: images)
            let preview = ModelRoutingPolicy.preview(
                configuration: configuration, providers: providers, cloudAllowed: allowed, imageCount: images)
            switch (decision, preview) {
            case (.serve(let ids), .serves(let provider)): #expect(ids.first == provider.id)
            case (.serve(let ids), .moves(let provider)): #expect(ids.first == provider.id)
            case (.stop(let stop), .stops(let reason, let offer)):
                #expect(stop.reason == reason && stop.offer == offer)
            default: Issue.record("\(configuration) with \(images) images: \(decision) vs \(preview)")
            }
        }
    }

    @Test("the preview says a message is moved only when the switching mode moves it")
    func previewMoves() {
        let switching = RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "local")
        let preview = ModelRoutingPolicy.preview(
            configuration: switching, providers: [local, cloud], imageCount: 1)
        #expect(preview == .moves(to: cloud))
        #expect(
            ModelRoutingPolicy.preview(configuration: switching, providers: [local, cloud], imageCount: 0)
                == .serves(local))
    }
}

/// One row of the preview-versus-decision table.
private struct PreviewCase {
    let configuration: RoutingConfiguration
    let providers: [ProviderStatus]
    let allowed: Bool
    let images: Int

    init(_ configuration: RoutingConfiguration, _ providers: [ProviderStatus], _ allowed: Bool, _ images: Int) {
        self.configuration = configuration
        self.providers = providers
        self.allowed = allowed
        self.images = images
    }
}
