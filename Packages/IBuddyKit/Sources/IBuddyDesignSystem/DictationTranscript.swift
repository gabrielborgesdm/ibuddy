public import SwiftUI

/// What has been heard so far, shown where the text field is while the person speaks.
///
/// Settled words are normal text and words that may still be corrected are dimmed. It matches the field's font and
/// padding so nothing jumps when listening starts or stops, grows to six lines, and then scrolls with the newest
/// words in view.
public struct DictationTranscript: View {
    private let text: ComposerDictation.Text
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The height of one line of body text, which grows with the text size.
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22

    /// Creates the transcript.
    public init(_ text: ComposerDictation.Text) {
        self.text = text
    }

    /// The words, with their weight, joined into one text.
    private var attributed: AttributedString { Self.attributed(text) }

    /// What VoiceOver reads: the draft with the settled words, without the words that may still change.
    static func accessibilityValue(_ text: ComposerDictation.Text) -> String {
        text.leading + text.trailing
    }

    /// Settled words in the primary color and words that may change in the secondary one.
    static func attributed(_ text: ComposerDictation.Text) -> AttributedString {
        var leading = AttributedString(text.leading)
        leading.foregroundColor = .primary
        var provisional = AttributedString(text.provisional)
        provisional.foregroundColor = .secondary
        var trailing = AttributedString(text.trailing)
        trailing.foregroundColor = .primary
        return leading + provisional + trailing
    }

    private var words: some View {
        Group {
            if text.isEmpty {
                Text(DSString.resolve("composer.listening")).foregroundStyle(.secondary)
            } else {
                Text(attributed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // New words replace the old at once. Animating the change would fade between two copies of the text at
        // different scroll positions, which shows words twice for a moment.
        .contentTransition(.identity)
        .transaction(value: text, Self.replaceWithoutAnimation)
    }

    /// New words, and dimmed words turning normal, replace the old ones at once, whatever the motion setting.
    static func replaceWithoutAnimation(_ transaction: inout Transaction) {
        transaction.animation = nil
    }

    public var body: some View {
        // The words take the room they need up to six lines. Past that they scroll with the newest in view.
        CappedHeight(maxHeight: lineHeight * 6) {
            ScrollView { words }
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.vertical, Spacing.s)
        .transaction { if reduceMotion { $0.animation = nil } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DSString.resolve("composer.listening"))
        // Only what is settled is spoken. Provisional words change too fast to be read out.
        .accessibilityValue(Self.accessibilityValue(text))
        .accessibilityIdentifier("composer.transcript")
    }
}

/// Sizes its one child to its natural height, but no taller than `maxHeight`.
///
/// A `ScrollView` takes all the room it is offered, so this is what lets it hug short text.
private struct CappedHeight: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
