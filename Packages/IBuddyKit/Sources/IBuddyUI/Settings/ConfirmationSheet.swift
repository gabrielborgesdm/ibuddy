internal import IBuddyDesignSystem
public import SwiftUI

extension View {
    /// Shows the confirmation `presenter` is waiting on in a sheet.
    ///
    /// Closing the sheet without choosing counts as dismissing the confirmation, so the tool doesn't run.
    public func confirmationSheet(_ presenter: ConfirmationSheetPresenter) -> some View {
        sheet(
            item: Binding(
                get: { presenter.pending },
                set: { if $0 == nil { presenter.answer(.dismissed) } })
        ) { pending in
            ConfirmationCard(
                summary: pending.request.summary,
                asksBecauseOfUntrustedContent: pending.request.reason == .untrustedContent,
                allowsAlwaysAllow: pending.request.allowsAlwaysAllow,
                onApprove: { always in presenter.answer(.approve(alwaysAllow: always)) },
                onDeny: { presenter.answer(.deny) }
            )
            .padding(Spacing.l)
            .presentationDetents([.medium, .large])
            .interactiveDismissDisabled(false)
        }
    }
}
