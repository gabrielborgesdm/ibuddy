public import SwiftUI

/// One line of a before/after preview, for ``ChangesView``.
public struct ChangesLine: Sendable, Hashable {
    /// What the action does to the line.
    public enum Kind: Sendable, Hashable {
        /// Unchanged: shown for context.
        case context
        /// There after the action only.
        case added
        /// There before the action only.
        case removed
        /// Lines left out of the preview.
        case skipped
    }

    /// What the action does to the line.
    public let kind: Kind
    /// The line, without its line break.
    public let text: String

    /// Creates a line.
    public init(_ kind: Kind, _ text: String = "") {
        self.kind = kind
        self.text = text
    }
}

/// A before/after preview of lines: what an action will add and remove, with a few lines around it.
///
/// Lines wrap and never scroll sideways. "−" and "+" sit in a leading column, so a change is never told only by color;
/// a removed line is also struck through. The fill is opaque (never glass) and the tints keep primary text at 4.5:1
/// or more in light and dark. Control characters and bidirectional overrides in a line show as `⟨U+202E⟩`, so a line
/// that was written to mislead can't hide what it is. VoiceOver reads "Added: …" and "Removed: …", and unchanged lines
/// without a prefix.
public struct ChangesView: View {
    private let lines: [ChangesLine]
    @ScaledMetric(relativeTo: .body) private var marker = 18
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Creates the preview.
    public init(_ lines: [ChangesLine]) {
        self.lines = lines
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IBColor.surface(contrast))
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Color.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("changes.preview")
    }

    private func row(_ line: ChangesLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Text(verbatim: Self.symbol(line.kind))
                .frame(width: marker, alignment: .center)
                .accessibilityHidden(true)
            Text(verbatim: Self.shown(line))
                .strikethrough(line.kind == .removed)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.body.monospaced())
        .foregroundStyle(line.kind == .skipped ? Color.secondary : Color.primary)
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(tint(line.kind))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(line))
    }

    // MARK: What a line shows

    static func symbol(_ kind: ChangesLine.Kind) -> String {
        switch kind {
        case .context: ""
        case .added: "+"
        case .removed: "\u{2212}"
        case .skipped: "\u{22EF}"
        }
    }

    /// The line as shown: a skipped run is a "⋯" in the leading column and nothing else.
    static func shown(_ line: ChangesLine) -> String {
        line.kind == .skipped ? "" : visible(line.text)
    }

    static func spoken(_ line: ChangesLine) -> String {
        let text = visible(line.text).isEmpty ? DSString.resolve("changes.blankLine") : visible(line.text)
        switch line.kind {
        case .context: return text
        case .added: return String(format: DSString.resolve("changes.added %@"), text)
        case .removed: return String(format: DSString.resolve("changes.removed %@"), text)
        case .skipped: return DSString.resolve("changes.skipped")
        }
    }

    /// `text` with what can't be seen or can mislead made visible (see ``IBVisibleText``).
    static func visible(_ text: String) -> String { IBVisibleText.escaping(text) }

    private func tint(_ kind: ChangesLine.Kind) -> Color {
        switch kind {
        case .added: IBColor.diffAdded(scheme)
        case .removed: IBColor.diffRemoved(scheme)
        case .context, .skipped: Color.clear
        }
    }

}

#Preview("Change: tick a task") {
    ChangesView([
        ChangesLine(.skipped), ChangesLine(.context, "## Contas"), ChangesLine(.removed, "- [ ] Unimed - 14"),
        ChangesLine(.added, "- [x] Unimed - 14"), ChangesLine(.context, "- [ ] Aluguel - 5"), ChangesLine(.skipped),
    ])
    .padding()
}

#Preview("Add, largest text, dark") {
    ChangesView([
        ChangesLine(.context, "- Cadeado: 1234-demo"), ChangesLine(.added, "- test: 123"),
        ChangesLine(
            .added, "A very long line that has to wrap instead of scrolling sideways, whatever the text size is."),
    ])
    .padding()
    .dynamicTypeSize(.accessibility5)
    .preferredColorScheme(.dark)
}
