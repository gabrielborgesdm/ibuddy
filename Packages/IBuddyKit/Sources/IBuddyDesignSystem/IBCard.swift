public import SwiftUI

/// The frame every result card sits in: a title, an optional symbol, and the card's own content.
public struct IBCard<Content: View>: View {
    private let title: String
    private let systemImage: String?
    private let content: Content

    /// Creates a card.
    public init(title: String, systemImage: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            header
            content
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.card))
        .accessibilityElement(children: .contain)
    }

    /// What VoiceOver treats the card's title as: a heading.
    static var titleTraits: AccessibilityTraits { .isHeader }

    @ViewBuilder private var header: some View {
        if let systemImage {
            Label(title, systemImage: systemImage).font(.headline).foregroundStyle(IBColor.brandTint)
                .accessibilityAddTraits(Self.titleTraits)
        } else {
            Text(title).font(.headline).accessibilityAddTraits(Self.titleTraits)
        }
    }
}
