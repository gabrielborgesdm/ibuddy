internal import Foundation
public import IBuddyCore
public import IBuddyServices

/// Why a provider stopped a turn.
public enum StopReason: Sendable, Hashable {
    /// The provider can't serve, for a reason it reports (signed out, plan limit reached, turned off and so on).
    case unavailable(UnavailableReason)
    /// The provider couldn't be reached.
    case network
    /// The provider is rate limiting requests.
    case rateLimited
    /// The provider doesn't offer the model the user chose.
    case modelNotOffered
    /// The turn has data that can't leave the device, and the provider is in the cloud.
    case dataMustStayOnDevice
    /// The turn has images and the provider can't read images.
    case cannotReadImages
    /// The turn has images, and no provider that is available can read images.
    case noModelCanReadImages
    /// The turn has more images than the provider can take within its context window.
    ///
    /// - Parameter limit: How many images the provider takes, which may be `0`.
    case tooManyImages(limit: Int)

    /// A stable text for saving, such as `network` or `unavailable.signedOut`.
    public var token: String {
        switch self {
        case .unavailable(let reason): "unavailable.\(reason.token)"
        case .network: "network"
        case .rateLimited: "rateLimited"
        case .modelNotOffered: "modelNotOffered"
        case .dataMustStayOnDevice: "dataMustStayOnDevice"
        case .cannotReadImages: "cannotReadImages"
        case .noModelCanReadImages: "noModelCanReadImages"
        case .tooManyImages(let limit): "tooManyImages.\(limit)"
        }
    }

    /// The reason a ``token`` stands for, or `nil` when it isn't one.
    public init?(token: String) {
        switch token {
        case "network": self = .network
        case "rateLimited": self = .rateLimited
        case "modelNotOffered": self = .modelNotOffered
        case "dataMustStayOnDevice": self = .dataMustStayOnDevice
        case "cannotReadImages": self = .cannotReadImages
        case "noModelCanReadImages": self = .noModelCanReadImages
        default:
            if token.hasPrefix("tooManyImages."), let limit = Int(token.dropFirst("tooManyImages.".count)) {
                self = .tooManyImages(limit: limit)
                return
            }
            guard token.hasPrefix("unavailable."),
                let reason = UnavailableReason.allCases.first(where: { "unavailable.\($0.token)" == token })
            else { return nil }
            self = .unavailable(reason)
        }
    }
}

extension UnavailableReason {
    fileprivate var token: String { String(describing: self) }
}

/// A provider a stopped turn can be answered with instead.
public struct ProviderOffer: Sendable, Hashable, Codable {
    /// The provider's id.
    public let id: ProviderID
    /// The name shown to the user.
    public let displayName: String
    /// Whether the model runs on this device.
    public let isOnDevice: Bool

    /// Creates an offer.
    public init(id: ProviderID, displayName: String, isOnDevice: Bool) {
        self.id = id
        self.displayName = displayName
        self.isOnDevice = isOnDevice
    }

    init(_ status: ProviderStatus) {
        self.init(id: status.id, displayName: status.displayName, isOnDevice: status.isOnDevice)
    }
}

/// A turn that ended because its provider couldn't serve it.
///
/// Nothing else was asked: the user decides what happens next.
public struct ProviderStop: Sendable, Hashable, Codable {
    /// The provider that couldn't serve, or `nil` when there was none to choose.
    public let providerID: ProviderID?
    /// The name of that provider, as shown to the user.
    public let providerName: String
    /// Why it couldn't.
    public let reason: StopReason
    /// The provider that can answer instead, if there is one.
    public let offer: ProviderOffer?
    /// Why each other provider can't serve either, when there's no offer.
    public let issues: [RoutingFailure.Issue]

    /// Creates a stop.
    public init(
        providerID: ProviderID?, providerName: String, reason: StopReason, offer: ProviderOffer? = nil,
        issues: [RoutingFailure.Issue] = []
    ) {
        self.providerID = providerID
        self.providerName = providerName
        self.reason = reason
        self.offer = offer
        self.issues = issues
    }

    // MARK: Saving

    private struct Saved: Codable {
        var providerID: ProviderID?
        var providerName: String
        var reason: String
        var offer: ProviderOffer?
        var issues: [RoutingFailure.Issue]
    }

    /// The stop as it is saved in a conversation.
    public func stored(retired: Bool = false) -> StoredStop {
        let saved = Saved(
            providerID: providerID, providerName: providerName, reason: reason.token, offer: offer, issues: issues)
        let text = (try? JSONEncoder().encode(saved)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
        return StoredStop(reason: text, offeredProviderID: offer?.id.rawValue, retired: retired)
    }

    /// The stop a conversation saved, or `nil` when it can't be read.
    public init?(stored: StoredStop) {
        guard let saved = try? JSONDecoder().decode(Saved.self, from: Data(stored.reason.utf8)),
            let reason = StopReason(token: saved.reason)
        else { return nil }
        self.init(
            providerID: saved.providerID, providerName: saved.providerName, reason: reason, offer: saved.offer,
            issues: saved.issues)
    }

    public init(from decoder: any Decoder) throws {
        let saved = try Saved(from: decoder)
        guard let reason = StopReason(token: saved.reason) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Unknown stop reason \(saved.reason)"))
        }
        self.init(
            providerID: saved.providerID, providerName: saved.providerName, reason: reason, offer: saved.offer,
            issues: saved.issues)
    }

    public func encode(to encoder: any Encoder) throws {
        try Saved(
            providerID: providerID, providerName: providerName, reason: reason.token, offer: offer, issues: issues
        ).encode(to: encoder)
    }
}

extension StoredMessage {
    /// The stop this message carries, with whether its actions are still live.
    public var providerStop: (stop: ProviderStop, isLive: Bool)? {
        guard let stored = stop, let value = ProviderStop(stored: stored) else { return nil }
        return (value, !stored.retired)
    }
}

extension ProviderStop {
    /// One line that says why the turn stopped, naming the provider where the reason doesn't.
    public var message: String {
        switch reason {
        case .unavailable(let reason): reason.userMessage
        case .network: StopMessage.network(providerName)
        case .rateLimited: StopMessage.rateLimited(providerName)
        case .modelNotOffered: StopMessage.modelNotOffered(providerName)
        case .dataMustStayOnDevice: StopMessage.dataMustStayOnDevice
        case .cannotReadImages: StopMessage.cannotReadImages(providerName)
        case .noModelCanReadImages: StopMessage.noModelCanReadImages
        case .tooManyImages(let limit): StopMessage.tooManyImages(providerName, limit: limit)
        }
    }
}
