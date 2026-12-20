public import SwiftUI

/// Asks the user to approve something the assistant wants to do.
public struct ConfirmationCard: View {
    private let summary: String
    private let reason: String?
    private let allowsAlwaysAllow: Bool
    private let isDestructive: Bool
    private let onApprove: (_ alwaysAllow: Bool) -> Void
    private let onDeny: () -> Void

    /// Creates a card.
    ///
    /// - Parameters:
    ///   - summary: What will happen, in a sentence.
    ///   - asksBecauseOfUntrustedContent: Whether IBuddy asks although the tool may be always-allowed, because the
    ///     conversation used untrusted content. The card says so.
    ///   - allowsAlwaysAllow: Whether to offer "Always allow".
    ///   - isDestructive: Whether the action deletes data. The approve button becomes a red
    ///     "Delete" and the header shows a trash symbol.
    ///   - onApprove: Called when the user allows it. `alwaysAllow` says whether to remember the choice.
    ///   - onDeny: Called when the user declines.
    public init(
        summary: String, asksBecauseOfUntrustedContent: Bool = false, allowsAlwaysAllow: Bool,
        isDestructive: Bool = false, onApprove: @escaping (_ alwaysAllow: Bool) -> Void, onDeny: @escaping () -> Void
    ) {
        self.summary = summary
        self.reason = asksBecauseOfUntrustedContent ? DSString.resolve("confirmation.reason.untrusted") : nil
        self.allowsAlwaysAllow = allowsAlwaysAllow
        self.isDestructive = isDestructive
        self.onApprove = onApprove
        self.onDeny = onDeny
    }

    /// What the approve button says: "Delete" for a deletion, and the usual word for anything else.
    static func approveLabel(isDestructive: Bool) -> String {
        DSString.resolve(isDestructive ? "confirmation.delete" : "confirmation.approve")
    }

    public var body: some View {
        IBCard(
            title: DSString.resolve("confirmation.title"), systemImage: isDestructive ? "trash" : "checkmark.shield"
        ) {
            Text(summary).font(.body).fixedSize(horizontal: false, vertical: true)
            if let reason {
                Label(reason, systemImage: "exclamationmark.shield")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("confirmation.reason")
            }
            VStack(spacing: Spacing.s) {
                Button(role: isDestructive ? .destructive : nil) {
                    onApprove(false)
                } label: {
                    Text(Self.approveLabel(isDestructive: isDestructive))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(isDestructive ? Color.red : IBColor.brandTint)
                .accessibilityIdentifier("confirmation.approve")
                Button(role: .cancel, action: onDeny) {
                    Text(DSString.resolve("confirmation.deny")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("confirmation.deny")
                if allowsAlwaysAllow {
                    Button {
                        onApprove(true)
                    } label: {
                        Text(DSString.resolve("confirmation.always")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("confirmation.always")
                }
            }
            .controlSize(.large)
        }
    }
}
