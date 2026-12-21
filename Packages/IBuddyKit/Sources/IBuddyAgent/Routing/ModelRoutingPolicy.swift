public import IBuddyCore

/// What the routing policy needs to know about one provider.
public struct ProviderStatus: Sendable, Hashable {
    /// The provider's id.
    public let id: ProviderID
    /// The name shown to the user.
    public let displayName: String
    /// Whether the model runs on this device.
    public let isOnDevice: Bool
    /// Whether it can serve right now.
    public let availability: ProviderAvailability
    /// Whether the model reads images.
    public let supportsVision: Bool
    /// How many images one message can have for the model to take them with its context window, or `nil` when
    /// it doesn't read images.
    ///
    /// The number doesn't depend on what is typed, so it doesn't change while the user types.
    public let maxImagesPerMessage: Int?
    /// The model's context window, in tokens.
    public let contextWindow: Int

    /// Creates a status.
    public init(
        id: ProviderID, displayName: String, isOnDevice: Bool, availability: ProviderAvailability,
        supportsVision: Bool = false, maxImagesPerMessage: Int? = nil, contextWindow: Int = 0
    ) {
        self.id = id
        self.displayName = displayName
        self.isOnDevice = isOnDevice
        self.availability = availability
        self.supportsVision = supportsVision
        self.maxImagesPerMessage = maxImagesPerMessage
        self.contextWindow = contextWindow
    }

    /// How a message with `imageCount` images fares with this model.
    func imageFit(_ imageCount: Int) -> ImageFit {
        guard imageCount > 0 else { return .fits }
        guard supportsVision else { return .cannotRead }
        if let limit = maxImagesPerMessage, imageCount > limit { return .tooMany(limit: limit) }
        return .fits
    }
}

/// Whether a model can take the images of a message.
enum ImageFit: Equatable {
    case fits
    case cannotRead
    case tooMany(limit: Int)

    /// The stop reason for images that don't fit.
    ///
    /// A model that can't read images is "no model can" when none of the available `providers` can.
    func reason(among providers: [ProviderStatus]) -> StopReason? {
        switch self {
        case .fits: nil
        case .cannotRead:
            providers.contains { $0.availability.isAvailable && $0.supportsVision }
                ? .cannotReadImages : .noModelCanReadImages
        case .tooMany(let limit): .tooManyImages(limit: limit)
        }
    }
}

/// The user's routing settings.
public struct RoutingConfiguration: Sendable, Hashable {
    /// How providers are chosen.
    public var mode: RoutingMode
    /// The provider the user chose as their default, if any.
    public var defaultProviderID: ProviderID?
    /// Whether the conversation has data that can't leave the device and the user chose to keep it there.
    ///
    /// Such a conversation is routed like `RoutingMode.onDeviceOnly`, whatever the mode.
    public var staysOnDevice: Bool

    /// Creates a configuration.
    public init(mode: RoutingMode = .userDefault, defaultProviderID: ProviderID? = nil, staysOnDevice: Bool = false) {
        self.mode = mode
        self.defaultProviderID = defaultProviderID
        self.staysOnDevice = staysOnDevice
    }

    /// The mode that applies to the conversation.
    var effectiveMode: RoutingMode { staysOnDevice ? .onDeviceOnly : mode }
}

/// What the routing policy decided for a turn.
public enum RoutingDecision: Sendable, Hashable {
    /// Try these, in order. Each is available and allowed.
    case serve([ProviderID])
    /// No provider may serve the turn, so it stops.
    case stop(ProviderStop)
}

/// What a draft's turn would do if it were sent now, for the composer to say before the user sends.
public enum RoutingPreview: Sendable, Hashable {
    /// The conversation's own model answers.
    case serves(ProviderStatus)
    /// The switching mode moves the turn to another model, because the conversation's can't take the images.
    case moves(to: ProviderStatus)
    /// The turn would stop, with what is offered instead, if anything.
    case stops(StopReason, offer: ProviderOffer?)
}

/// Decides which provider serves a turn (design D5).
///
/// It is a pure function: the same inputs always give the
/// same answer.
public enum ModelRoutingPolicy {
    /// The providers to try for a turn.
    ///
    /// - Parameters:
    ///   - configuration: The user's routing settings.
    ///   - providers: Every configured provider, in the order of the user's Settings.
    ///   - cloudAllowed: Whether everything in the turn may be sent to a cloud provider.
    ///   - imageCount: How many images the current message has. A model that can't read or take them is never
    ///     served, and in the switching mode is skipped.
    /// - Returns: The providers to try, or the stop that says why none may serve the turn and what is offered.
    public static func decide(
        configuration: RoutingConfiguration, providers: [ProviderStatus], cloudAllowed: Bool, imageCount: Int = 0
    ) -> RoutingDecision {
        let mode = configuration.effectiveMode
        let candidates = Self.candidates(
            mode: mode, defaultProviderID: configuration.defaultProviderID, providers: providers)
        let allowed = candidates.filter { cloudAllowed || $0.isOnDevice }.filter { $0.availability.isAvailable }
        // The switching mode moves a message with images to a model that can take them. Every other mode
        // keeps its one model, so a model that can't take the images ends the turn.
        let available = allowed.filter { mode == .fallbackChain ? $0.imageFit(imageCount) == .fits : true }
        if let first = available.first {
            if let reason = first.imageFit(imageCount).reason(among: providers) {
                return .stop(
                    stop(
                        for: first, reason: reason, configuration: configuration, providers: providers,
                        cloudAllowed: cloudAllowed, imageCount: imageCount))
            }
            return .serve(available.map(\.id))
        }
        if let first = allowed.first, let reason = first.imageFit(imageCount).reason(among: providers) {
            return .stop(
                stop(
                    for: first, reason: reason, configuration: configuration, providers: providers,
                    cloudAllowed: cloudAllowed, imageCount: imageCount))
        }

        guard let first = candidates.first else {
            return .stop(
                ProviderStop(
                    providerID: nil, providerName: "", reason: .unavailable(.missingConfiguration),
                    issues: issues(in: providers, mode: mode, cloudAllowed: cloudAllowed, excluding: nil)))
        }
        let reason: StopReason
        switch first.availability {
        case .unavailable(let why) where cloudAllowed || first.isOnDevice: reason = .unavailable(why)
        default: reason = .dataMustStayOnDevice
        }
        return .stop(
            stop(
                for: first, reason: reason, configuration: configuration, providers: providers,
                cloudAllowed: cloudAllowed, imageCount: imageCount))
    }

    /// What a turn with `imageCount` images would do now.
    ///
    /// It runs the same decision as ``decide(configuration:providers:cloudAllowed:imageCount:)``, so the
    /// composer's notice always matches what sending does.
    public static func preview(
        configuration: RoutingConfiguration, providers: [ProviderStatus], cloudAllowed: Bool = true,
        imageCount: Int
    ) -> RoutingPreview {
        switch decide(
            configuration: configuration, providers: providers, cloudAllowed: cloudAllowed, imageCount: imageCount)
        {
        case .serve(let ids):
            guard let first = ids.first.flatMap({ id in providers.first { $0.id == id } }) else {
                return .stops(.unavailable(.missingConfiguration), offer: nil)
            }
            let home = candidates(
                mode: configuration.effectiveMode, defaultProviderID: configuration.defaultProviderID,
                providers: providers
            ).first
            return home == nil || home?.id == first.id ? .serves(first) : .moves(to: first)
        case .stop(let stop):
            return .stops(stop.reason, offer: stop.offer)
        }
    }

    /// The stop for `provider` failing for `reason`, with the provider it offers instead.
    ///
    /// - Parameters:
    ///   - provider: The provider that couldn't serve.
    ///   - reason: Why.
    ///   - configuration: The user's routing settings.
    ///   - providers: Every configured provider, with its availability as it is now.
    ///   - cloudAllowed: Whether everything in the turn may be sent to a cloud provider.
    ///   - imageCount: How many images the message has. Only a provider that can take them is offered.
    /// - Returns: The stop, with the provider to offer, or the reasons nothing can be offered.
    public static func stop(
        for provider: ProviderStatus, reason: StopReason, configuration: RoutingConfiguration,
        providers: [ProviderStatus], cloudAllowed: Bool, imageCount: Int = 0
    ) -> ProviderStop {
        let offered = offer(
            excluding: provider.id, configuration: configuration, providers: providers, cloudAllowed: cloudAllowed,
            imageCount: imageCount)
        return ProviderStop(
            providerID: provider.id, providerName: provider.displayName, reason: reason,
            offer: offered.map(ProviderOffer.init),
            issues: offered == nil
                ? issues(
                    in: providers, mode: configuration.effectiveMode, cloudAllowed: cloudAllowed, excluding: provider.id
                )
                : [],
            involvesImages: imageCount > 0)
    }

    /// The provider a stopped turn can be answered with instead of `excluded`.
    ///
    /// It is the first available, allowed provider in the order of the switching mode: the default, then
    /// on-device, then the others. "On-device only" never offers one.
    public static func offer(
        excluding excluded: ProviderID, configuration: RoutingConfiguration, providers: [ProviderStatus],
        cloudAllowed: Bool, imageCount: Int = 0
    ) -> ProviderStatus? {
        guard configuration.effectiveMode != .onDeviceOnly else { return nil }
        return chain(defaultProviderID: configuration.defaultProviderID, providers: providers)
            .first {
                $0.id != excluded && $0.availability.isAvailable && (cloudAllowed || $0.isOnDevice)
                    && $0.imageFit(imageCount) == .fits
            }
    }

    /// Why each provider the mode allows can't serve, other than `excluded`.
    private static func issues(
        in providers: [ProviderStatus], mode: RoutingMode, cloudAllowed: Bool, excluding excluded: ProviderID?
    ) -> [RoutingFailure.Issue] {
        providers.compactMap { provider -> RoutingFailure.Issue? in
            guard provider.id != excluded, provider.isOnDevice || (mode != .onDeviceOnly && cloudAllowed),
                case .unavailable(let reason) = provider.availability
            else { return nil }
            return RoutingFailure.Issue(providerName: provider.displayName, reason: reason)
        }
    }

    /// Every provider the mode allows, in the order to try them, before availability and data rules apply.
    private static func candidates(
        mode: RoutingMode, defaultProviderID: ProviderID?, providers: [ProviderStatus]
    ) -> [ProviderStatus] {
        let chosen = defaultProviderID.flatMap { id in providers.first { $0.id == id } }
        let onDevice = providers.filter(\.isOnDevice)
        switch mode {
        case .onDeviceOnly: return onDevice
        case .userDefault: return [chosen ?? onDevice.first ?? providers.first].compactMap { $0 }
        case .fallbackChain: return chain(defaultProviderID: defaultProviderID, providers: providers)
        }
    }

    /// The default provider, then the on-device ones, then the rest in the order of Settings.
    private static func chain(defaultProviderID: ProviderID?, providers: [ProviderStatus]) -> [ProviderStatus] {
        let chosen = defaultProviderID.flatMap { id in providers.first { $0.id == id } }
        var ordered: [ProviderStatus] = []
        for provider in [chosen].compactMap({ $0 }) + providers.filter(\.isOnDevice) + providers
        where !ordered.contains(provider) {
            ordered.append(provider)
        }
        return ordered
    }
}
