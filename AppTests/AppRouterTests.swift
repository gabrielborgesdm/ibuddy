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

        #expect(router.path == [conversation])
        #expect(router.takePendingAccess(for: conversation) == nil)
    }

    @Test("the app's own link for a conversation that needs access does ask for it")
    func ownLinksCanRequestAccess() {
        let router = AppRouter()

        router.open(.conversation(conversation, needsAccess: .reminders))

        #expect(router.takePendingAccess(for: conversation) == .reminders)
        #expect(router.takePendingAccess(for: conversation) == nil, "It is asked for once")
    }

    @Test("the Quick Ask link opens Quick Ask")
    func quickAskLink() throws {
        let router = AppRouter()
        router.open(url: try #require(URL(string: "ibuddy://quick-ask")))
        #expect(router.showsQuickAsk)
    }
}
