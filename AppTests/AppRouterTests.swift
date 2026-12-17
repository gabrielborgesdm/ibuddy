import Foundation
import IBuddyAgent
import IBuddyPluginSDK
import Testing

@testable import IBuddy

@Suite("App router")
@MainActor
struct AppRouterTests {
    private let conversation = UUID()

    @Test("a link from outside can't ask for a permission prompt")
    func outsideLinksCannotRequestAccess() throws {
        let router = AppRouter()
        let url = try #require(URL(string: "ibuddy://conversation/\(conversation)?access=reminders"))

        router.open(url: url)

        #expect(router.path == [.existing(conversation)])
        #expect(router.takePendingAccess(for: conversation) == nil)
    }

    @Test("the app's own link for a conversation that needs access does ask for it")
    func ownLinksCanRequestAccess() {
        let router = AppRouter()

        router.open(.conversation(conversation, needsAccess: .reminders))

        #expect(router.takePendingAccess(for: conversation) == .reminders)
        #expect(router.takePendingAccess(for: conversation) == nil, "It is asked for once")
    }

    @Test("the Quick Ask link opens a new conversation")
    func quickAskLink() throws {
        let router = AppRouter()
        router.open(url: try #require(URL(string: "ibuddy://quick-ask")))
        #expect(router.path.count == 1)
        guard case .new = router.path.first else {
            Issue.record("The link opens a new conversation")
            return
        }
    }

    @Test("every new conversation is a screen of its own")
    func newConversationsAreDistinct() {
        let router = AppRouter()
        router.startNewConversation()
        let first = router.path
        router.startNewConversation()
        #expect(router.path.count == 1)
        #expect(router.path != first)
    }
}
