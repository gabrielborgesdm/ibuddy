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
    /// How many web pages the turn cited, so Sources shows only when there are some.
    public var sourceCount: Int
    /// Shows the turn's sources.
    public var onShowSources: (() -> Void)?

    /// Creates the content.
    public init(
        modelLabel: String, shareText: String, onCopy: @escaping () -> Void, sourceCount: Int = 0,
        onShowSources: (() -> Void)? = nil
    ) {
        self.modelLabel = modelLabel
        self.shareText = shareText
        self.onCopy = onCopy
        self.sourceCount = sourceCount
        self.onShowSources = onShowSources
    }

    /// Whether the row offers Sources.
    var showsSources: Bool { sourceCount > 0 && onShowSources != nil }
}

/// The row under a finished answer: which model wrote it, then Sources when the turn cited pages, Copy and
/// Share.
///
/// Sources sits before Copy, so Copy and Share stay in the same place at the trailing edge. When the labels
/// don't fit on one line, the buttons show only their icons, and at accessibility sizes the row is a column.
public struct AnswerActions: View {
    private let content: AnswerActionsContent
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates the row.
    public init(_ content: AnswerActionsContent) { self.content = content }

    public var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading) {
                    modelLabel
                    buttons(sourcesIconOnly: false, iconOnly: false)
                }
            } else {
                // Sources gives up its title first, then the model label wraps, so Copy and Share keep their
                // titles, and their place, whenever they fit.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.m) {
                        modelLabel.fixedSize()
                        Spacer(minLength: 0)
                        buttons(sourcesIconOnly: false, iconOnly: false)
                    }
                    HStack(spacing: Spacing.m) {
                        modelLabel.fixedSize()
                        Spacer(minLength: 0)
                        buttons(sourcesIconOnly: true, iconOnly: false)
                    }
                    // ViewThatFits measures ideal sizes, and a label's ideal width is one line, so
                    // this one asks for none and wraps into whatever room the buttons leave.
                    HStack(spacing: Spacing.m) {
                        modelLabel.frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                        buttons(sourcesIconOnly: true, iconOnly: false)
                    }
                    HStack(spacing: Spacing.m) {
                        modelLabel
                        Spacer(minLength: 0)
                        buttons(sourcesIconOnly: true, iconOnly: true)
                    }
                }
            }
        }
        .frame(minHeight: AnswerLayoutMetrics.footerHeight, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var modelLabel: some View {
        Text(content.modelLabel)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(String(format: DSString.resolve("answer.model.label"), content.modelLabel))
            .accessibilityIdentifier("answer.model")
            // The buttons are taller and start higher, so without this VoiceOver would read them first.
            .accessibilitySortPriority(1)
    }

    @ViewBuilder
    private func buttons(sourcesIconOnly: Bool, iconOnly: Bool) -> some View {
        if content.showsSources, let onShowSources = content.onShowSources {
            Button(action: onShowSources) {
                actionLabel(DSString.resolve("answer.sources"), systemImage: "link", iconOnly: sourcesIconOnly)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(DSString.resolve("answer.sources"))
            .accessibilityValue("\(content.sourceCount)")
            .accessibilityInputLabels([DSString.resolve("answer.sources")])
            .accessibilityIdentifier("answer.sources")
        }
        CopyFeedbackButton(iconOnly: iconOnly, action: content.onCopy)
        ShareLink(item: content.shareText) {
            actionLabel(DSString.resolve("answer.share"), systemImage: "square.and.arrow.up", iconOnly: iconOnly)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(DSString.resolve("answer.share"))
        .accessibilityIdentifier("answer.share")
    }

    private func actionLabel(_ title: String, systemImage: String, iconOnly: Bool) -> some View {
        Label(title, systemImage: systemImage)
            .labelStyle(ActionLabelStyle(iconOnly: iconOnly))
            .font(.footnote.weight(.medium))
            .frame(minWidth: iconOnly ? 44 : nil, minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// A label that shows its title and icon, or only its icon.
///
/// The title stays for VoiceOver and Voice Control.
struct ActionLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            Label(configuration)
                .fixedSize()
        }
    }
}

/// An assistant answer: the full width of the conversation, with no bubble.
///
/// Under it sits one slot, the same height whether it holds the streaming marker or the action row, so the text
/// above doesn't move when the answer finishes.
public struct AnswerLayout<Content: View>: View {
    private let isStreaming: Bool
    private let showsStreamingMarker: Bool
    private let actions: AnswerActionsContent?
    private let showsActionRow: Bool
    private let onSelectText: (() -> Void)?
    private let content: Content

    /// Creates an answer.
    ///
    /// - Parameters:
    ///   - isStreaming: Whether the answer is still arriving. A marker is shown under it.
    ///   - showsStreamingMarker: Whether to show that marker. It is hidden while something else says what IBuddy is
    ///     doing under the answer, such as a web search that started after the first words.
    ///   - actions: What Copy and Share take, for the whole turn. Used by the long-press menu even when the row
    ///     isn't shown.
    ///   - showsActionRow: Whether to show the row of actions. It is for the last answer of a turn that has ended.
    ///   - onSelectText: Opens the answer's own text in a sheet where part of it can be selected, for the
    ///     long-press menu.
    ///   - content: The answer's text.
    public init(
        isStreaming: Bool, showsStreamingMarker: Bool = true, actions: AnswerActionsContent? = nil,
        showsActionRow: Bool = false, onSelectText: (() -> Void)? = nil, @ViewBuilder content: () -> Content
    ) {
        self.isStreaming = isStreaming
        self.showsStreamingMarker = showsStreamingMarker
        self.actions = actions
        self.showsActionRow = showsActionRow
        self.onSelectText = onSelectText
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            if isStreaming {
                if showsStreamingMarker { StreamingMarker() }
            } else if showsActionRow, let actions {
                AnswerActions(actions)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if !isStreaming {
                if let actions {
                    if actions.showsSources, let onShowSources = actions.onShowSources {
                        Button(DSString.resolve("answer.sources"), systemImage: "link", action: onShowSources)
                    }
                    Button(DSString.resolve("copy.copy"), systemImage: "doc.on.doc", action: actions.onCopy)
                    ShareLink(item: actions.shareText) {
                        Label(DSString.resolve("answer.share"), systemImage: "square.and.arrow.up")
                    }
                }
                if let onSelectText { SelectTextButton(action: onSelectText) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DSString.resolve("message.author.assistant"))
    }
}
