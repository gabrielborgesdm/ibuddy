public import SwiftUI

/// A Copy button that says "Copied" with a checkmark for a moment after it is tapped.
///
/// It plays the success haptic and posts a "Copied" announcement for VoiceOver. It doesn't know how to copy: the
/// caller's `action` writes to the clipboard.
public struct CopyFeedbackButton: View {
    /// How long the checkmark and "Copied" stay.
    static let confirmation = Duration.milliseconds(1_500)

    private let compact: Bool
    private let iconOnly: Bool
    private let action: () -> Void
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    /// Creates the button.
    ///
    /// - Parameters:
    ///   - compact: Whether it is the small variant used in a code block's header.
    ///   - iconOnly: Whether to show only the icon. The title stays for VoiceOver and Voice Control.
    ///   - action: Puts what the button copies on the clipboard.
    public init(compact: Bool = false, iconOnly: Bool = false, action: @escaping () -> Void) {
        self.compact = compact
        self.iconOnly = iconOnly
        self.action = action
    }

    public var body: some View {
        Button {
            action()
            copied = true
            AccessibilityNotification.Announcement(DSString.resolve("copy.copied")).post()
            resetTask?.cancel()
            resetTask = Task {
                try? await Task.sleep(for: Self.confirmation)
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            Label(
                DSString.resolve(copied ? "copy.copied" : "copy.copy"),
                systemImage: copied ? "checkmark" : "doc.on.doc"
            )
            .labelStyle(ActionLabelStyle(iconOnly: iconOnly))
            .font(compact ? .footnote : .footnote.weight(.medium))
            .contentTransition(.symbolEffect(.replace))
            .frame(minWidth: iconOnly ? 44 : nil, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .sensoryFeedback(.success, trigger: copied) { _, copied in copied }
        .onDisappear { resetTask?.cancel() }
        // Named explicitly, so it keeps its name when only its icon shows.
        .accessibilityLabel(DSString.resolve(copied ? "copy.copied" : "copy.copy"))
        .accessibilityInputLabels([DSString.resolve("copy.copy")])
        .accessibilityIdentifier("copy.button")
    }
}
