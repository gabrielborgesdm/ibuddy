import Foundation
import Testing
import UserNotifications

@testable import IBuddy

/// A notification can show on a locked screen, so it says nothing about the answer or the tool.
@Suite("Handoff notifications")
struct HandoffNotificationTests {
    private let link = URL(string: "ibuddy://conversation/6F9619FF-8B86-D011-B42D-00C04FC964FF")!

    @Test("the answer-ready notification has fixed text and opens the conversation")
    func completed() {
        let content = HandoffNotification.completed(opening: link)

        #expect(content.body == String(localized: "handoff.done.body"))
        #expect(content.userInfo[NotificationOpener.urlKey] as? String == link.absoluteString)
    }

    @Test("the confirmation notification has fixed text and opens the conversation")
    func needsConfirmation() {
        let content = HandoffNotification.needsConfirmation(opening: link)

        #expect(content.body == String(localized: "handoff.confirm.body"))
        #expect(content.userInfo[NotificationOpener.urlKey] as? String == link.absoluteString)
    }
}
