internal import Foundation

/// What the chat and quick actions say when a provider can't serve a turn, apart from the reasons a provider
/// reports for itself (see ``UnavailableReason``).
public enum StopMessage {
    /// `provider` couldn't be reached.
    public static func network(_ provider: String) -> String { localized("stop.network \(provider)") }

    /// `provider` is limiting requests.
    public static func rateLimited(_ provider: String) -> String { localized("stop.rateLimited \(provider)") }

    /// `provider` doesn't offer the model the user chose.
    public static func modelNotOffered(_ provider: String) -> String { localized("stop.modelNotOffered \(provider)") }

    /// The turn has data that can't leave the device.
    public static var dataMustStayOnDevice: String { localized("stop.dataMustStayOnDevice") }
}
