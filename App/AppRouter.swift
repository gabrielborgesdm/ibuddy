import Foundation
import IBuddyAgent
import IBuddyPluginSDK
import Observation

/// Where the app is showing, and the links that move it.
///
/// Deep links, notification taps and intents all go through ``open(_:)``.
@Observable @MainActor
final class AppRouter {
    /// The conversations pushed on the history screen, last on top.
    var path: [UUID] = []
    /// Whether the Quick Ask panel is showing.
    var showsQuickAsk = false
    /// Whether Settings is showing.
    var showsSettings = false
    /// A permission to ask for before answering the conversation again, by conversation.
    private(set) var pendingAccess: [UUID: SystemPermission] = [:]

    /// Follows `link`.
    func open(_ link: DeepLink) {
        switch link {
        case .quickAsk:
            showsQuickAsk = true
        case .conversation(let id, let permission):
            showsQuickAsk = false
            if let permission { pendingAccess[id] = permission }
            path = [id]
        }
    }

    /// Follows `url` if it is one of ours.
    ///
    /// A link that comes from outside the app, such as one another app opens, can't ask for a permission prompt.
    /// Only the app's own intents do that, through ``open(_:)``.
    func open(url: URL) {
        guard let link = DeepLink(url: url) else { return }
        switch link {
        case .conversation(let id, _): open(.conversation(id, needsAccess: nil))
        case .quickAsk: open(link)
        }
    }

    /// The permission to ask for when `conversationID` opens, which it is then no longer waiting for.
    func takePendingAccess(for conversationID: UUID) -> SystemPermission? {
        pendingAccess.removeValue(forKey: conversationID)
    }
}
