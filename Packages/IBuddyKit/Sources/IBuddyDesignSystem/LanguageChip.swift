public import SwiftUI

/// The language that is being dictated: a globe, its name and a chevron.
///
/// It drops to a short code when the name doesn't fit, but its accessibility label always has the full name.
public struct LanguageChip: View {
    private let name: String
    private let code: String

    /// Creates the chip.
    ///
    /// - Parameters:
    ///   - name: The language's name, for example "Portuguese (Brazil)".
    ///   - code: A short code for tight spaces, for example `PT`.
    public init(name: String, code: String) {
        self.name = name
        self.code = code
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            label(name)
            label(code)
        }
        .font(.subheadline)
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.xs)
        .background(.quaternary, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(name: name))
        .accessibilityHint(DSString.resolve("composer.language.hint"))
        .accessibilityInputLabels([DSString.resolve("composer.language.voiceControl"), name])
        .accessibilityAddTraits(.isButton)
    }

    /// What VoiceOver reads: the full name, even when the chip shows the code.
    static func accessibilityLabel(name: String) -> String {
        String(format: DSString.resolve("composer.language.label"), name)
    }

    private func label(_ title: String) -> some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "globe")
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down").font(.caption2)
        }
    }
}
