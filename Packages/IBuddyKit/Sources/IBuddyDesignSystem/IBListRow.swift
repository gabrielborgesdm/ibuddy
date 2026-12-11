public import SwiftUI

/// A row in a card or a list: a title, a secondary line, and something on the trailing side.
///
/// At accessibility text sizes the trailing text moves under the title, so nothing is cut off.
public struct IBListRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let title: String
    private let subtitle: String?
    private let trailing: String?
    private let systemImage: String?

    /// Creates a row.
    public init(title: String, subtitle: String? = nil, trailing: String? = nil, systemImage: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
        self.systemImage = systemImage
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(IBColor.brandTint).accessibilityHidden(true)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xs) { texts }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: Spacing.xs) { titleAndSubtitle }
                    Spacer(minLength: Spacing.s)
                    if let trailing { Text(trailing).font(.callout).foregroundStyle(.secondary) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var titleAndSubtitle: some View {
        Text(title).font(.body)
        if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
    }

    @ViewBuilder private var texts: some View {
        titleAndSubtitle
        if let trailing { Text(trailing).font(.callout).foregroundStyle(.secondary) }
    }
}
