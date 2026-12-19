internal import MarkdownUI
public import SwiftUI

extension Theme {
    /// The markdown look of IBuddy's answers.
    ///
    /// A heading scale, paragraphs and list items spaced with the design system's tokens, inline code on a
    /// soft background, block quotes with a leading bar, tables that scroll sideways, and code blocks with a
    /// language label and a Copy button. There is no syntax highlighting.
    @MainActor static var ibuddy: Theme {
        Theme()
            .text {
                ForegroundColor(.primary)
                BackgroundColor(nil)
            }
            .code {
                FontFamilyVariant(.monospaced)
                FontSize(.em(0.9))
                BackgroundColor(Color.secondary.opacity(0.12))
            }
            .heading1 { configuration in
                configuration.label
                    .markdownMargin(top: .rem(1.25), bottom: .rem(0.5))
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(.em(1.5))
                    }
            }
            .heading2 { configuration in
                configuration.label
                    .markdownMargin(top: .rem(1.25), bottom: .rem(0.5))
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(.em(1.25))
                    }
            }
            .heading3 { configuration in
                configuration.label
                    .markdownMargin(top: .rem(1), bottom: .rem(0.5))
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(.em(1.1))
                    }
            }
            .heading4 { configuration in
                configuration.label
                    .markdownMargin(top: .rem(1), bottom: .rem(0.5))
                    .markdownTextStyle { FontWeight(.semibold) }
            }
            .paragraph { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.2))
                    .markdownMargin(top: .zero, bottom: .em(0.8))
            }
            .blockquote { configuration in
                configuration.label
                    .relativePadding(.leading, length: .em(1))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.secondary.opacity(0.6)).frame(width: 3)
                    }
                    .markdownTextStyle { ForegroundColor(.secondary) }
                    .markdownMargin(top: .zero, bottom: .em(0.8))
            }
            .listItem { configuration in
                configuration.label.markdownMargin(top: .em(0.25))
            }
            .codeBlock { configuration in
                IBCodeBlock(language: configuration.language, content: configuration.content) {
                    configuration.label
                }
                .markdownMargin(top: .zero, bottom: .em(0.8))
            }
            .table { configuration in
                ScrollView(.horizontal, showsIndicators: true) {
                    configuration.label.fixedSize(horizontal: true, vertical: true)
                }
                .markdownMargin(top: .zero, bottom: .em(0.8))
            }
            .tableCell { configuration in
                configuration.label
                    .markdownTextStyle {
                        if configuration.row == 0 { FontWeight(.semibold) }
                    }
                    .fixedSize(horizontal: true, vertical: true)
                    .relativePadding(.horizontal, length: .em(0.7))
                    .relativePadding(.vertical, length: .em(0.35))
            }
            .thematicBreak {
                Divider().markdownMargin(top: .em(1.5), bottom: .em(1.5))
            }
    }
}

/// A fenced code block: a header with the language and a Copy button, and the code in a monospaced font that
/// scrolls sideways instead of wrapping.
struct IBCodeBlock<Code: View>: View {
    @Environment(\.ibCopyText) private var copyText
    let language: String?
    let content: String
    @ViewBuilder let code: () -> Code

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language?.isEmpty == false ? language ?? "" : DSString.resolve("code.label"))
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(
                        language?.isEmpty == false
                            ? String(format: DSString.resolve("code.label.named"), language ?? "")
                            : DSString.resolve("code.label")
                    )
                    // The Copy button is taller and starts higher, so without this VoiceOver would read it first.
                    .accessibilitySortPriority(1)
                Spacer(minLength: Spacing.s)
                CopyFeedbackButton(compact: true) { copyText(content) }
            }
            .accessibilityElement(children: .contain)
            .padding(.horizontal, Spacing.m)
            .padding(.top, Spacing.xs)
            ScrollView(.horizontal, showsIndicators: true) {
                code()
                    .fixedSize(horizontal: true, vertical: true)
                    .markdownTextStyle {
                        FontFamilyVariant(.monospaced)
                        FontSize(.em(0.9))
                        BackgroundColor(nil)
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.bottom, Spacing.m)
            }
        }
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.card))
        .accessibilityElement(children: .contain)
    }
}

/// Puts text on the clipboard, for the Copy button of a code block.
///
/// The design system doesn't touch the clipboard itself: the screen that shows the answer sets this with
/// `.environment(\.ibCopyText, IBCopyTextAction { … })`.
public struct IBCopyTextAction: Sendable, Equatable {
    private let action: @Sendable (String) -> Void

    /// Creates the action.
    public init(_ action: @escaping @Sendable (String) -> Void) {
        self.action = action
    }

    /// Puts `text` on the clipboard.
    public func callAsFunction(_ text: String) {
        action(text)
    }

    /// Always equal.
    ///
    /// A screen sets one action for as long as it shows, and closures can't be compared, so treating every new one
    /// as a change would only redraw the code blocks on every update.
    public static func == (_: Self, _: Self) -> Bool { true }
}

extension EnvironmentValues {
    /// Puts text on the clipboard, for the Copy button of a code block.
    @Entry public var ibCopyText = IBCopyTextAction { _ in }
}
