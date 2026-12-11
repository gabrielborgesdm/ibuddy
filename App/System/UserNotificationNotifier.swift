import Foundation
import IBuddyAgent
import UserNotifications

/// Tells the user about a handed-off turn with local notifications.
struct UserNotificationNotifier: HandoffNotifying {
    func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func notifyCompleted(opening url: URL) async {
        await post(HandoffNotification.completed(opening: url), identifier: "handoff.done.\(url)")
    }

    func notifyNeedsConfirmation(opening url: URL) async {
        await post(HandoffNotification.needsConfirmation(opening: url), identifier: "handoff.confirm.\(url)")
    }

    private func post(_ content: UNNotificationContent, identifier: String) async {
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}

/// What the handoff notifications say.
///
/// A notification can show on a locked screen, and what the answer or a confirmation says may be private or
/// written by someone else. So the text is fixed, and the details are shown only in the app, once it is open.
enum HandoffNotification {
    static func completed(opening url: URL) -> UNNotificationContent {
        content(title: String(localized: "handoff.done.title"), body: String(localized: "handoff.done.body"), url: url)
    }

    static func needsConfirmation(opening url: URL) -> UNNotificationContent {
        content(
            title: String(localized: "handoff.confirm.title"), body: String(localized: "handoff.confirm.body"),
            url: url)
    }

    private static func content(title: String, body: String, url: URL) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = [NotificationOpener.urlKey: url.absoluteString]
        return content
    }
}

/// Opens the link in a notification when the user taps it.
final class NotificationOpener: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let urlKey = "url"

    private let open: @Sendable (URL) -> Void

    init(open: @escaping @Sendable (URL) -> Void) {
        self.open = open
        super.init()
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let text = response.notification.request.content.userInfo[Self.urlKey] as? String,
            let url = URL(string: text)
        else { return }
        open(url)
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter, willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // The app is open, so the user is already looking at the answer or the confirmation sheet.
        []
    }
}
