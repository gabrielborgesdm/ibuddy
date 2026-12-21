internal import IBuddyCore
internal import SwiftUI

#if DEBUG
    private enum FormPreview {
        static func request(
            reason: ConfirmationReason? = nil, forward: Bool = false, to: String = "ana@example.com"
        ) -> ConfirmationRequest {
            let form = ConfirmationForm(
                readOnly: [.init(label: "From", value: "me@example.com")],
                fields: [
                    .init(key: "to", label: "To", kind: .addresses, value: to, isRequired: true),
                    .init(key: "cc", label: "Cc", kind: .addresses, value: ""),
                    .init(key: "bcc", label: "Bcc", kind: .addresses, value: ""),
                    .init(key: "subject", label: "Subject", kind: .line, value: "Lunch on Friday", isRequired: true),
                    .init(
                        key: "body", label: "Message", kind: .text,
                        value: "Hi Ana,\n\nAre we still on for Friday?\n\n- 12:30\n- The usual place"),
                ],
                files: forward
                    ? [.init(id: "original:0", name: "Booking.pdf", size: 120_000, isRemovable: false)]
                    : [.init(id: "file:Photo 1.jpg", name: "Photo 1.jpg", size: 1_400_000, isRemovable: true)],
                allowsAddingFiles: true, maxTotalBytes: 25 * 1_024 * 1_024, maxFiles: 10, needsTextOrFile: !forward,
                textKey: "body")
            return ConfirmationRequest(
                toolID: ToolID(pluginID: "ibuddy.mail", toolName: "send_mail"), summary: "Send email",
                allowsAlwaysAllow: false, reason: reason, title: forward ? "Forward" : "Send email",
                symbol: "paperplane",
                action: .send,
                details: ConfirmationDetails(
                    quoted: forward
                        ? .init(title: "Forwarded message", text: "Ana\nBooking\n\nYour booking is confirmed.") : nil,
                    form: form))
        }

        @MainActor static func sheet(_ request: ConfirmationRequest) -> some View {
            Color.clear.sheet(isPresented: .constant(true)) {
                if let details = request.details, let form = details.form {
                    ConfirmationFormSheet(
                        request: request, details: details,
                        model: ConfirmationFormModel(form: form, changes: details.changes),
                        onApprove: { _, _ in }, onDeny: {})
                }
            }
        }

        // MARK: A vault write

        static let senhas: [ChangeLine] = [
            .init(.skipped), .init(.context, "- Cadeado: 1234-demo"), .init(.context, "- Garagem: 9012-demo"),
            .init(.added, "- test: 123"),
        ]

        /// A note write: Note and Vault as read-only lines, the text as the one Markdown field.
        static func note(
            title: String, symbol: String, action: ConfirmationAction, note: String, text: String? = nil,
            changes: [ChangeLine] = [], files: [ConfirmationForm.File] = [], destructive: Bool = false,
            reason: ConfirmationReason? = .untrustedContent
        ) -> ConfirmationRequest {
            let form = ConfirmationForm(
                readOnly: [.init(label: "Note", value: note), .init(label: "Vault", value: "Personal")],
                fields: text.map {
                    [.init(key: "text", label: "Text to add", kind: .markdown, value: $0, isRequired: true)]
                } ?? [],
                files: files)
            return ConfirmationRequest(
                toolID: ToolID(pluginID: "ibuddy.obsidian", toolName: "add_to_note"), summary: title,
                allowsAlwaysAllow: false, reason: reason, isDestructive: destructive, title: title, symbol: symbol,
                action: action, details: ConfirmationDetails(form: form, changes: changes))
        }

        static let add = note(
            title: "Add to Note", symbol: "text.badge.plus", action: .add, note: "Senhas", text: "- test: 123",
            changes: senhas)
        static let create = note(
            title: "Create Note", symbol: "doc.badge.plus", action: .create, note: "test 123 (in Inbox)",
            text: "The formula for acceleration is a = Δv / Δt.", changes: [], reason: nil)
        static let change = note(
            title: "Change Note", symbol: "pencil", action: .change, note: "Contas mensais",
            text: "- [x] Unimed - 14",
            changes: [
                .init(.context, "## Contas"), .init(.removed, "- [ ] Unimed - 14"), .init(.added, "- [x] Unimed - 14"),
                .init(.context, "- [ ] Aluguel - 5"),
            ])
        static let remove = note(
            title: "Remove from Note", symbol: "minus.circle", action: .remove, note: "Contas mensais", text: nil,
            changes: [
                .init(.context, "## Contas"), .init(.removed, "- [ ] Unimed - 14"),
                .init(.context, "- [ ] Aluguel - 5"),
            ],
            destructive: true)
        static let save = note(
            title: "Save to Vault", symbol: "square.and.arrow.down", action: .save, note: "Lisbon trip",
            text: "Day one at the hotel.\n\n![[IMG_1234.heic]]",
            changes: [.init(.context, "## Day one"), .init(.added, "![[IMG_1234.heic]]")],
            files: [
                .init(
                    id: "file", name: "IMG_1234.heic", size: 3_100_000, isRemovable: false,
                    detail: "Includes its location")
            ])
        static let long = note(
            title: "Add to Note", symbol: "text.badge.plus", action: .add, note: "Shopping",
            text: (1...200).map { "- [ ] Item \($0)" }.joined(separator: "\n"),
            changes: [.init(.context, "## Shopping"), .init(.added, "- [ ] Item 1")] + [.init(.skipped)])
    }

    #Preview("New message") { FormPreview.sheet(FormPreview.request()) }
    #Preview("Untrusted, invalid address") {
        FormPreview.sheet(FormPreview.request(reason: .untrustedContent, to: "ana.example.com"))
    }
    #Preview("Forward, large text") {
        FormPreview.sheet(FormPreview.request(forward: true)).dynamicTypeSize(.accessibility5)
    }
    #Preview("Add to note") { FormPreview.sheet(FormPreview.add) }
    #Preview("Create note") { FormPreview.sheet(FormPreview.create) }
    #Preview("Change note") { FormPreview.sheet(FormPreview.change) }
    #Preview("Remove from note") { FormPreview.sheet(FormPreview.remove) }
    #Preview("Save a located photo") { FormPreview.sheet(FormPreview.save) }
    #Preview("200 lines, largest text") { FormPreview.sheet(FormPreview.long).dynamicTypeSize(.accessibility5) }
    #Preview("Change note, dark") { FormPreview.sheet(FormPreview.change).preferredColorScheme(.dark) }
#endif
