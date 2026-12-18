import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

@Suite("Component snapshots", .disabled(if: isMacInCI, "Mac snapshots are checked on the Mac that recorded them"))
@MainActor
struct ComponentSnapshotTests {
    private static let answer = """
        Here is what I found:

        - Milk
        - Eggs
        - Bread

        Anything else?
        """

    @Test(.spec("chat/list-in-an-answer"))
    func listInAnAnswer() {
        assertSnapshots(
            of: MessageBubble(author: .assistant) { MarkdownText(Self.answer) }, named: "assistant-list")
    }

    @Test("message bubbles")
    func messageBubbles() {
        assertSnapshots(
            of: VStack(spacing: Spacing.s) {
                MessageBubble(author: .user, text: "What's on my reminders for tomorrow, and is anything late?")
                MessageBubble(author: .assistant) { StreamingText("You have **three** reminders.", isStreaming: false) }
            }, named: "conversation")
    }

    @Test("a streaming answer")
    func streamingText() {
        assertSnapshots(
            of: MessageBubble(author: .assistant) {
                StreamingText("Let me check\n\n```swift\nlet x = 1", isStreaming: true)
            },
            named: "streaming-open-fence")
    }

    @Test("markdown with a remote image and code")
    func markdown() {
        assertSnapshots(
            of: MarkdownText(
                "## Fox\n![a red fox](https://example.com/fox.png)\n\n`inline` and a [link](https://example.com)\n\n```\ncode()\n```"
            ), named: "markdown")
    }

    @Test("the composer")
    func composer() {
        assertSnapshots(
            of: VStack(spacing: Spacing.l) {
                Composer(text: .constant(""), isStreaming: false, onSend: {}, onStop: {})
                Composer(text: .constant("Remind me to buy milk"), isStreaming: false, onSend: {}, onStop: {})
                Composer(text: .constant(""), isStreaming: true, onSend: {}, onStop: {})
            }, named: "composer")
    }

    @Test(.spec("design-system/reduce-transparency"))
    func composerIsOpaqueWithReduceTransparency() {
        assertSnapshots(
            of: Composer(text: .constant("Remind me to buy milk"), isStreaming: false, onSend: {}, onStop: {})
                .environment(\.ibForceOpaqueSurfaces, true),
            named: "composer-opaque")
    }

    @Test("a card with rows")
    func cardWithRows() {
        assertSnapshots(
            of: IBCard(title: "Reminders", systemImage: "checklist") {
                IBListRow(title: "Buy milk", subtitle: "Groceries", trailing: "Tomorrow, 9:00", systemImage: "circle")
                IBListRow(title: "Call the bank about the new account", subtitle: "Reminders", trailing: "Friday")
            }, named: "card-rows")
    }

    @Test("a confirmation")
    func confirmationCard() {
        assertSnapshots(
            of: ConfirmationCard(
                summary: "Add the reminder \u{201C}Buy milk\u{201D}, due Friday, December 11 at 9:00 AM, to Reminders?",
                allowsAlwaysAllow: true, onApprove: { _ in }, onDeny: {}),
            named: "confirmation")
    }

    @Test("an empty state")
    func emptyState() {
        assertSnapshots(
            of: EmptyState(
                title: "No conversations yet", message: "Ask IBuddy anything to get started.",
                systemImage: "bubble.left.and.bubble.right"),
            named: "empty")
    }

    #if os(iOS)
        @Test(.spec("design-system/largest-accessibility-text-size"))
        func largestAccessibilityTextSize() {
            assertSnapshots(
                of: VStack(spacing: Spacing.l) {
                    MessageBubble(author: .user, text: "What's on my reminders?")
                    Composer(text: .constant("Remind me to buy milk"), isStreaming: false, onSend: {}, onStop: {})
                    ConfirmationCard(
                        summary: "Add the reminder \u{201C}Buy milk\u{201D} to Reminders?", allowsAlwaysAllow: true,
                        onApprove: { _ in }, onDeny: {})
                }, named: "largest-text", in: [.lightLargest, .darkLargest])
        }
    #endif

    @Test(.spec("design-system/dark-appearance"))
    func darkAppearance() {
        assertSnapshots(
            of: VStack(spacing: Spacing.l) {
                MessageBubble(author: .assistant, text: "You have three reminders.")
                IBCard(title: "Reminders", systemImage: "checklist") { IBListRow(title: "Buy milk", trailing: "9:00") }
                ConfirmationCard(
                    summary: "Add the reminder \u{201C}Buy milk\u{201D}?", allowsAlwaysAllow: false,
                    onApprove: { _ in },
                    onDeny: {})
            }, named: "dark", in: [.dark])
    }
}
