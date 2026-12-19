import CoreGraphics
import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

#if canImport(AppKit)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// The height `view` takes at phone width.
@MainActor
func fittedHeight(_ view: some View, width: CGFloat = 390, textSize: DynamicTypeSize = .large) -> CGFloat {
    let sized = view.frame(width: width).dynamicTypeSize(textSize)
    #if canImport(AppKit)
        return NSHostingView(rootView: sized).fittingSize.height
    #else
        return UIHostingController(rootView: sized)
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    #endif
}

/// The width `view` takes when nothing limits it, as in a strip that scrolls sideways.
@MainActor
func idealWidth(_ view: some View, textSize: DynamicTypeSize = .large) -> CGFloat {
    let sized = view.fixedSize(horizontal: true, vertical: false).dynamicTypeSize(textSize)
    #if canImport(AppKit)
        return NSHostingView(rootView: sized).fittingSize.width
    #else
        return UIHostingController(rootView: sized)
            .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width
    #endif
}

/// Pieces of the chat for tests: thumbnails, attachments and an answer's actions.
@MainActor
enum ChatSamples {
    static func thumbnail(_ hue: CGFloat) -> Image {
        guard
            let context = CGContext(
                data: nil, width: 120, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return Image(systemName: "photo") }
        context.setFillColor(red: hue, green: 0.5, blue: 1 - hue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 90))
        guard let image = context.makeImage() else { return Image(systemName: "photo") }
        return Image(decorative: image, scale: 1)
    }

    static func photos(_ count: Int) -> [AttachmentItem] {
        (0..<count).map {
            AttachmentItem(
                name: "Photo \($0 + 1)", kind: .image, thumbnail: thumbnail(CGFloat($0) / CGFloat(max(count, 1))))
        }
    }

    static let pdf = AttachmentItem(
        name: "Residential lease agreement for the apartment on Rua Augusta, signed copy.pdf", kind: .document,
        typeLabel: "PDF", sizeText: "2.3 MB")

    /// A document that couldn't be read, with a long name: the chip's longest state.
    static let failedPDF = AttachmentItem(
        name: "Quarterly expense report with every receipt scanned, final version.pdf", kind: .document,
        typeLabel: "PDF", sizeText: "8.1 MB", state: .failed)

    static let preparingPDF = AttachmentItem(
        name: "Meeting notes.pdf", kind: .document, typeLabel: "PDF", sizeText: "120 KB",
        state: .preparing(progress: 0.4))

    static let actions = AnswerActionsContent(modelLabel: "GPT-6 Luna", shareText: "Hi!", onCopy: {})

    static let longLine =
        "let message = \"This line of code is much longer than a phone screen is wide, so it scrolls sideways.\""

    static let table = """
        | Day | Mon | Tue | Wed | Thu | Fri | Sat | Sun |
        |-----|-----|-----|-----|-----|-----|-----|-----|
        | Run | 5 km | — | 8 km | — | 5 km | 12 km | — |
        | Gym | — | Legs | — | Arms | — | — | Rest |
        """
}

@Suite("Chat pieces")
@MainActor
struct ChatPiecesTests {
    @Test(.spec("chat/answer-finishing-doesn-t-move-the-text-above-it"))
    func finishingKeepsTheTextInPlace() {
        let text = "Here is an answer long enough to take a couple of lines on a phone-width screen."
        let streaming = fittedHeight(
            AnswerLayout(isStreaming: true, actions: ChatSamples.actions) { MarkdownText(text) })
        let finished = fittedHeight(
            AnswerLayout(isStreaming: false, actions: ChatSamples.actions, showsActionRow: true) { MarkdownText(text) })
        let bare = fittedHeight(AnswerLayout(isStreaming: false) { MarkdownText(text) })

        #expect(streaming == finished, "The marker and the action row take the same room")
        #expect(streaming > bare, "…a slot under the text, not nothing")
    }

    @Test(.spec("design-system/thinking-indicator-with-reduce-motion"))
    func indicatorsAreStillWithReduceMotion() {
        #expect(PulsingDot.phases(reduceMotion: true).count == 1, "One opacity: the dot doesn't pulse")
        #expect(PulsingDot.phases(reduceMotion: false).count == 2, "Without Reduce Motion it pulses")
    }

    @Test(.spec("design-system/many-attachments-at-the-largest-text-size"))
    func manyAttachmentsAtTheLargestTextSize() {
        // The tallest chips: a failed one shows its state on up to two lines.
        let items = ChatSamples.photos(8) + [ChatSamples.failedPDF, ChatSamples.preparingPDF]
        let tray = fittedHeight(
            AttachmentTray(items: items, onRemove: { _ in }), textSize: .accessibility3)
        // A row is as tall as its tallest item: a chip on an iPhone, where text grows more, a thumbnail on the Mac.
        let oneRow =
            [ChatSamples.photos(1), [ChatSamples.failedPDF], [ChatSamples.preparingPDF]].map { items in
                fittedHeight(AttachmentTray(items: items, onRemove: { _ in }), textSize: .accessibility3)
            }.max() ?? 0
        #expect(tray <= oneRow + 1, "Ten attachments take one row, which scrolls sideways: \(tray) vs \(oneRow)")
        let thumbnail = fittedHeight(
            AttachmentThumbnail(ChatSamples.photos(1)[0], onRemove: {}), textSize: .accessibility3)
        #expect(thumbnail <= 80, "A thumbnail stops growing at 80 points: \(thumbnail)")
        #if os(iOS)
            #expect(thumbnail > 64, "…after growing with the text, which the Mac doesn't scale: \(thumbnail)")
        #endif

        let composer = fittedHeight(
            Composer(
                text: .constant("Compare these"), isStreaming: false,
                attachments: ComposerAttachments(
                    items: items,
                    notice: ComposerNoticeContent(
                        message: "Apple Intelligence takes up to 2 images. Remove 8, or switch to GPT-5.",
                        symbol: "photo", actionTitle: "Switch to GPT-5", priority: .state)),
                onSend: {}, onStop: {}), textSize: .accessibility3)
        // An iPhone is about 844 points tall and the keyboard takes about 340 of them.
        #expect(composer < 500, "The field and Send stay on screen above the keyboard: \(composer)")
    }

    @Test(.spec("chat-attachments/long-file-name-at-the-largest-text-size"))
    func longFileNameAtTheLargestTextSize() {
        let sent = FileChip(ChatSamples.pdf, onOpen: {})
        let width = idealWidth(sent, textSize: .accessibility3)
        #expect(abs(width - 300) < 1, "The chip keeps a fixed width instead of one wide line: \(width)")
        let oneLine = fittedHeight(FileChip(ChatSamples.preparingPDF, onOpen: {}), textSize: .accessibility3)
        let wrapped = fittedHeight(sent, textSize: .accessibility3)
        #expect(wrapped > oneLine, "…and the long name wraps onto more lines: \(wrapped) vs \(oneLine)")
        #if os(iOS)
            assertSnapshots(
                of: UserMessage(text: "What does it say?", attachments: [ChatSamples.pdf] + ChatSamples.photos(1)),
                named: "message-long-file-name-largest", in: [.lightLargest, .darkLargest])
        #endif
    }

    /// A long line that wrapped would make the block taller than a one-line block.
    ///
    /// The snapshot shows the rest.
    @Test(.spec("chat/long-code-line-scrolls"))
    func longCodeLineDoesNotWrap() {
        let long = fittedHeight(MarkdownText("```swift\n\(ChatSamples.longLine)\n```"))
        let short = fittedHeight(MarkdownText("```swift\nlet x = 1\n```"))
        #expect(long == short, "The long line stays on one line, and the block scrolls sideways instead")
    }
}

@Suite("Chat piece snapshots", .disabled(if: isMacInCI, "Mac snapshots are checked on the Mac that recorded them"))
@MainActor
struct ChatPieceSnapshotTests {
    @Test(.spec("chat/question-and-answer-layout"))
    func questionAndAnswerLayout() {
        assertSnapshots(
            of: VStack(spacing: Spacing.m) {
                UserMessage(text: "hello")
                AnswerLayout(isStreaming: false, actions: ChatSamples.actions, showsActionRow: true) {
                    MarkdownText("Hi! What can I help you with today? I can check your reminders or answer a question.")
                }
            }, named: "question-and-answer")
    }

    @Test(.spec("chat/long-code-line-scrolls"))
    func longCodeLineScrolls() {
        assertSnapshots(of: MarkdownText("```swift\n\(ChatSamples.longLine)\n```"), named: "code-long-line")
    }

    @Test(.spec("chat/wide-table"))
    func wideTable() {
        assertSnapshots(of: MarkdownText(ChatSamples.table), named: "table-wide")
    }

    @Test(.spec("chat/code-block-still-streaming"))
    func codeBlockStillStreaming() {
        assertSnapshots(
            of: AnswerLayout(isStreaming: true) {
                // swiftlint:disable:next no_print
                StreamingText("Here you go:\n\n```swift\nfunc greet() {\n    print(\"hi\")", isStreaming: true)
            }, named: "code-streaming")
    }

    @Test(.spec("chat-attachments/message-with-only-attachments"))
    func messageWithOnlyAttachments() {
        assertSnapshots(of: UserMessage(text: "", attachments: ChatSamples.photos(2)), named: "message-photos-only")
    }

    @Test(.spec("chat-attachments/message-with-ten-images"))
    func messageWithTenImages() {
        assertSnapshots(
            of: UserMessage(text: "Which of these is the best?", attachments: ChatSamples.photos(10)),
            named: "message-ten-photos")
    }

    @Test(.spec("design-system/jump-button-with-reduce-transparency"))
    func jumpButtonIsOpaqueWithReduceTransparency() {
        assertSnapshots(
            of: JumpToLatestButton(action: {}).environment(\.ibForceOpaqueSurfaces, true), named: "jump-opaque")
    }

    @Test("the new chat pieces")
    func newChatPieces() {
        assertSnapshots(
            of: VStack(alignment: .leading, spacing: Spacing.m) {
                AttachmentTray(
                    items: ChatSamples.photos(2) + [ChatSamples.pdf], destinationNote: "Sent to ChatGPT (OpenAI)",
                    onRemove: { _ in })
                ComposerNotice(
                    ComposerNoticeContent(
                        message: "Apple Intelligence can't see images.", symbol: "photo",
                        actionTitle: "Switch to GPT-5", priority: .state),
                    onAction: {}, onDismiss: {})
                ToolStatusLine("Checking Reminders…")
                ThinkingIndicator()
                AnswerActions(ChatSamples.actions)
            }, named: "chat-pieces")
    }

    #if os(iOS)
        @Test(.spec("design-system/new-chat-pieces-at-the-largest-text-size"))
        func newChatPiecesAtTheLargestTextSize() {
            assertSnapshots(
                of: VStack(alignment: .leading, spacing: Spacing.m) {
                    FileChip(ChatSamples.pdf, onRemove: {})
                    AttachmentTray(
                        items: [ChatSamples.failedPDF] + ChatSamples.photos(2), onRemove: { _ in })
                    ComposerNotice(
                        ComposerNoticeContent(
                            message: "Apple Intelligence takes up to 2 images. Remove 3, or switch to GPT-6 Luna.",
                            symbol: "photo", actionTitle: "Switch to GPT-6 Luna", priority: .state),
                        onAction: {}, onDismiss: {})
                    AnswerActions(ChatSamples.actions)
                    ToolStatusLine("Checking Reminders…")
                    MarkdownText("```swift\nlet x = 1\n```\n\n" + ChatSamples.table)
                }, named: "chat-pieces-largest", in: [.lightLargest, .darkLargest])
        }
    #endif
}
