public import SwiftUI

/// Sizes shared by the pieces of an answer.
enum AnswerLayoutMetrics {
    /// The height of the row under an answer, so a marker and the actions that replace it take the same room.
    static let footerHeight: CGFloat = 44
}

/// What the row under a finished answer offers.
public struct AnswerActionsContent {
    /// The model that wrote the answer, such as "On this iPhone" or "GPT-5".
    public var modelLabel: String
    /// The whole turn's answer, to share and to copy.
    public var shareText: String
    /// Puts the answer on the clipboard.
    public var onCopy: () -> Void

    /// Creates the content.
    public init(modelLabel: String, shareText: String, onCopy: @escaping () -> Void) {
        self.modelLabel = modelLabel
        self.shareText = shareText
        self.onCopy = onCopy
    }
}

/// The row under a finished answer: which model wrote it, and Copy and Share.
public struct AnswerActions: View {
    private let content: AnswerActionsContent
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates the row.
    public init(_ content: AnswerActionsContent) { self.content = content }

    public var body: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: Spacing.m))
        layout {
            Text(content.modelLabel)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(String(format: DSString.resolve("answer.model.label"), content.modelLabel))
                .accessibilityIdentifier("answer.model")
                // The buttons are taller and start higher, so without this VoiceOver would read them first.
                .accessibilitySortPriority(1)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            CopyFeedbackButton(action: content.onCopy)
            ShareLink(item: content.shareText) {
                Label(DSString.resolve("answer.share"), systemImage: "square.and.arrow.up")
                    .font(.footnote.weight(.medium))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("answer.share")
        }
        .frame(minHeight: AnswerLayoutMetrics.footerHeight, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// An assistant answer: the full width of the conversation, with no bubble.
///
/// Under it sits one slot, the same height whether it holds the streaming marker or the action row, so the text
/// above doesn't move when the answer finishes.
public struct AnswerLayout<Content: View>: View {
    private let isStreaming: Bool
    private let actions: AnswerActionsContent?
    private let showsActionRow: Bool
    private let content: Content

    /// Creates an answer.
    ///
    /// - Parameters:
    ///   - isStreaming: Whether the answer is still arriving. A marker is shown under it.
    ///   - actions: What Copy and Share take, for the whole turn. Used by the long-press menu even when the row
    ///     isn't shown.
    ///   - showsActionRow: Whether to show the row of actions. It is for the last answer of a turn that has ended.
    ///   - content: The answer's text.
    public init(
        isStreaming: Bool, actions: AnswerActionsContent? = nil, showsActionRow: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.isStreaming = isStreaming
        self.actions = actions
        self.showsActionRow = showsActionRow
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            if isStreaming {
                StreamingMarker()
            } else if showsActionRow, let actions {
                AnswerActions(actions)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if let actions, !isStreaming {
                Button(DSString.resolve("copy.copy"), systemImage: "doc.on.doc", action: actions.onCopy)
                ShareLink(item: actions.shareText) {
                    Label(DSString.resolve("answer.share"), systemImage: "square.and.arrow.up")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DSString.resolve("message.author.assistant"))
    }
}
