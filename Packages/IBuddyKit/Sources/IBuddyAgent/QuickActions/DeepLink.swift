public import Foundation
public import IBuddyPluginSDK

/// Where a link into IBuddy goes.
///
/// Notifications, "Continue in IBuddy" and the Quick Ask control all open the app through these.
public enum DeepLink: Sendable, Hashable {
    /// A conversation. `needsAccess` is a permission the app should ask for before it answers again.
    case conversation(UUID, needsAccess: SystemPermission?)
    /// The Quick Ask panel, with the keyboard ready.
    case quickAsk

    /// The URL scheme IBuddy answers to.
    public static let scheme = "ibuddy"

    /// Reads `url`, or returns `nil` if it isn't one of ours.
    public init?(url: URL) {
        guard url.scheme == Self.scheme, let host = url.host else { return nil }
        switch host {
        case "quick-ask":
            self = .quickAsk
        case "conversation":
            guard let id = UUID(uuidString: url.lastPathComponent), url.pathComponents.count == 2 else { return nil }
            let access = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "access" }?.value
            self = .conversation(id, needsAccess: access.flatMap(SystemPermission.init(rawValue:)))
        default:
            return nil
        }
    }

    /// The URL for this link.
    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .quickAsk:
            components.host = "quick-ask"
        case .conversation(let id, let permission):
            components.host = "conversation"
            components.path = "/" + id.uuidString
            if let permission { components.queryItems = [URLQueryItem(name: "access", value: permission.rawValue)] }
        }
        return components.url ?? URL(fileURLWithPath: "/")
    }
}
