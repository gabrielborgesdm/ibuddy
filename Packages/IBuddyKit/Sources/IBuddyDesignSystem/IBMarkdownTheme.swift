internal import MarkdownUI
public import SwiftUI

extension Theme {
    /// The markdown look of IBuddy's answers.
    ///
    /// A heading scale, paragraphs and list items spaced with the design system's tokens, inline code on a
    /// soft background, block quotes with a leading bar, tables that scroll sideways, and code blocks with a
    /// language label and a Copy button. There is no syntax highlighting. A paragraph's citations show as chips
    /// under it.
    @MainActor static var ibuddy: Theme { ibuddy(chipsCitations: true) }

    /// The theme, with or without citation chips.
    ///
    /// The paragraph inside a cited paragraph is drawn without them, so it can't recurse.
    @MainActor static func ibuddy(chipsCitations: Bool) -> Theme {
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
            .ibHeadings()
            .paragraph { configuration in
                if chipsCitations {
                    CitedParagraph(configuration: configuration)
                        .markdownMargin(top: .zero, bottom: .em(0.8))
                } else {
                    configuration.label
                        .fixedSize(horizontal: false, vertical: true)
                        .relativeLineSpacing(.em(0.2))
                }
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
            .ibTaskLists()
            .codeBlock { configuration in
                IBCodeBlock(language: configuration.language, content: configuration.content) {
                    configuration.label
                }
                .markdownMargin(top: .zero, bottom: .em(0.8))
            }
            .ibTables()
            .thematicBreak {
                Divider().markdownMargin(top: .em(1.5), bottom: .em(1.5))
            }
    }
}

extension Theme {
    /// List items that read as one element when they are tasks, and the marker a task list item shows.
    @MainActor fileprivate func ibTaskLists() -> Theme {
        listItem { configuration in
            configuration.label
                .modifier(TaskItemAccessibility())
                .markdownMargin(top: .em(0.25))
        }
        // A checklist in an answer, "- [ ]" and "- [x]", is a secondary color so it isn't taken for the
        // checklist card's boxes, which can be tapped. VoiceOver reads the item as "<text>, done" or
        // "<text>, not done".
        .taskListMarker { configuration in
            Image(systemName: IBTaskMarker.symbol(isCompleted: configuration.isCompleted))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.secondary)
                .imageScale(.small)
                .relativeFrame(minWidth: .em(1.5), alignment: .trailing)
                .accessibilityHidden(true)
                .preference(key: TaskDoneKey.self, value: configuration.isCompleted ? .done : .open)
        }
    }
}

/// The box a task list item shows in a formatted answer or note.
enum IBTaskMarker {
    /// An empty box for a task still to do, a filled check for a done one.
    static func symbol(isCompleted: Bool) -> String { isCompleted ? "checkmark.square.fill" : "square" }
}

/// Whether the view is inside a task list item, and if so whether the task is done.
private enum TaskState: Equatable {
    case notATask, open, done
}

/// The state of the task list item that holds the view, passed up from its marker to the item.
private struct TaskDoneKey: PreferenceKey {
    static let defaultValue = TaskState.notATask
    static func reduce(value: inout TaskState, nextValue: () -> TaskState) {
        let next = nextValue()
        if next != .notATask { value = next }
    }
}

/// Makes a task list item one accessibility element, its text with "done" or "not done" as the value.
///
/// Other list items are left alone.
private struct TaskItemAccessibility: ViewModifier {
    @State private var state = TaskState.notATask

    func body(content: Content) -> some View {
        if state != .notATask {
            content
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(state == .done ? "markdown.task.done" : "markdown.task.open", bundle: .module))
                .onPreferenceChange(TaskDoneKey.self) { state = $0 }
        } else {
            content.onPreferenceChange(TaskDoneKey.self) { state = $0 }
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

/// A paragraph whose inline citations are drawn as chips in a row under it.
///
/// MarkdownUI can't put a view inside a run of text, so the chips go under the paragraph's last line. A
/// paragraph without citations is drawn exactly as before.
private struct CitedParagraph: View {
    let configuration: BlockConfiguration
    @Environment(\.ibSourceLedger) private var ledger

    var body: some View {
        let original = configuration.content.renderMarkdown()
        let (text, links) = Citations.extract(original, ledger: ledger)
        if links.isEmpty && text == original {
            paragraph(configuration.label)
        } else {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                paragraph(Markdown(text).markdownTheme(.ibuddy(chipsCitations: false)))
                if !links.isEmpty {
                    ChipFlow(spacing: Spacing.xs) {
                        ForEach(links, id: \.self) { link in
                            switch link {
                            case .web(let url): CitationChip(url: url)
                            case .source(let id, let title):
                                NoteCitationChip(
                                    id: id, title: title, kind: ledger.fileIDs.contains(id) ? .file : .note)
                            }
                        }
                    }
                }
            }
        }
    }

    private func paragraph(_ label: some View) -> some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .relativeLineSpacing(.em(0.2))
    }
}

/// Lays its views out in rows, wrapping to the next row when one doesn't fit.
struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let fitted = Self.size(of: subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(fitted))
                x += fitted.width + spacing
            }
            y += row.height + spacing
        }
    }

    /// A chip's size: its ideal size, or, when that is wider than a row, the row's width with its text wrapped,
    /// so a long site name is shown in full rather than cut off.
    private static func size(of subview: LayoutSubview, width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard ideal.width > width else { return ideal }
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = Self.size(of: subviews[index], width: width)
            let itemWidth = size.width
            let needed = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? itemWidth : current.width + spacing + itemWidth
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

extension Theme {
    /// The heading scale: semibold, from 1.5 em down to body size.
    @MainActor fileprivate func ibHeadings() -> Theme {
        self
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
    }
}

extension Theme {
    /// Tables that scroll sideways, with a semibold header row.
    @MainActor fileprivate func ibTables() -> Theme {
        self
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
    }
}
