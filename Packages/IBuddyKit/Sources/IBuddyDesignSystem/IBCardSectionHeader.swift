public import SwiftUI

/// A heading inside a card that groups the rows under it, such as a day in a week of events.
///
/// VoiceOver treats it as a heading, so the headings rotor moves through a long card.
public struct IBCardSectionHeader: View {
    private let title: String

    /// Creates a header.
    ///
    /// - Parameter title: The text of the heading, shown as it is.
    public init(_ title: String) {
        self.title = title
    }

    /// What VoiceOver treats the header as: a heading.
    static var traits: AccessibilityTraits { .isHeader }

    public var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Spacing.xs)
            .accessibilityAddTraits(Self.traits)
    }
}
