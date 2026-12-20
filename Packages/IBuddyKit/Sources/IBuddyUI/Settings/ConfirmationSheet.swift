internal import IBuddyCore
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
            ConfirmationSheetContent(
                request: pending.request,
                onApprove: { always in presenter.answer(.approve(alwaysAllow: always)) },
                onDeny: { presenter.answer(.deny) }
            )
            .presentationDetents([.medium, .large])
            .interactiveDismissDisabled(false)
        }
    }
}

/// What the confirmation sheet shows: the card, in a scroll view.
///
/// The card scrolls, so the longest summary and the reason line keep both buttons reachable at the largest text size.
struct ConfirmationSheetContent: View {
    let request: ConfirmationRequest
    let onApprove: (_ alwaysAllow: Bool) -> Void
    let onDeny: () -> Void

    var body: some View {
        ScrollView {
            ConfirmationCard(
                summary: request.summary, asksBecauseOfUntrustedContent: request.reason == .untrustedContent,
                allowsAlwaysAllow: request.allowsAlwaysAllow, isDestructive: request.isDestructive,
                onApprove: onApprove, onDeny: onDeny
            )
            .padding(Spacing.l)
        }
    }
}
