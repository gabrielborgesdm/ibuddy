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
            if let details = pending.request.details, let form = details.form {
                // An editable confirmation, such as an email: the user may change it before approving.
                ConfirmationFormSheet(
                    request: pending.request, details: details,
                    model: ConfirmationFormModel(form: form, changes: details.changes),
                    onApprove: { edits, always in
                        let answer: ConfirmationAnswer =
                            edits.map { .approveEdited($0, alwaysAllow: always) } ?? .approve(alwaysAllow: always)
                        presenter.answer(answer)
                    },
                    onDeny: { presenter.answer(.deny) }
                )
                .presentationDetents([.large])
            } else {
                ConfirmationSheetContent(
                    request: pending.request,
                    onApprove: { always in presenter.answer(.approve(alwaysAllow: always)) },
                    onDeny: { presenter.answer(.deny) }
                )
                // A confirmation with fields and a text opens large: a send is never approved from a peek.
                .presentationDetents(pending.request.details == nil ? [.medium, .large] : [.large])
                .interactiveDismissDisabled(false)
            }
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
        if let details = request.details {
            ConfirmationDetailCard(
                title: request.title ?? request.summary, systemImage: request.symbol ?? "checkmark.shield",
                fields: details.fields.map { .init(label: $0.label, value: $0.value) }, body: details.body,
                quotedTitle: details.quoted?.title, quotedText: details.quoted?.text, rows: details.rows,
                changes: details.changes.map(ChangesLine.init),
                asksBecauseOfUntrustedContent: request.reason == .untrustedContent,
                buttons: Self.buttons(for: request), allowsAlwaysAllow: request.allowsAlwaysAllow,
                onApprove: onApprove, onDeny: onDeny)
        } else {
            plain
        }
    }

    static func buttons(for request: ConfirmationRequest) -> ConfirmationButtons {
        // A request that names Remove keeps its word: it is destructive, but it deletes no whole item.
        if request.isDestructive, request.action != .remove { return .delete }
        switch request.action {
        case .allow: return .allow
        case .send: return .send
        case .saveDraft: return .saveDraft
        case .delete: return .delete
        case .add: return .add
        case .change: return .change
        case .create: return .create
        case .save: return .save
        case .remove: return .remove
        }
    }

    private var plain: some View {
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

extension ChangesLine {
    /// The preview line a tool's ``ChangeLine`` shows as.
    init(_ line: ChangeLine) {
        let kind: Kind =
            switch line.kind {
            case .context: .context
            case .added: .added
            case .removed: .removed
            case .skipped: .skipped
            }
        self.init(kind, line.text)
    }
}
