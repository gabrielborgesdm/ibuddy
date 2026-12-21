public import SwiftUI

/// A labeled value in a confirmation, such as "To" and an address.
public struct ConfirmationDetailField: Sendable, Hashable, Identifiable {
    public var id: String { label + "\u{0}" + value }
    /// The label.
    public let label: String
    /// The value, shown whole.
    public let value: String

    /// Creates a field.
    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Text the confirmations share.
public enum ConfirmationText {
    /// Why IBuddy asks after untrusted content.
    public static var untrustedReason: String { DSString.resolve("confirmation.reason.untrusted") }
}

/// The words on a confirmation's two buttons.
public enum ConfirmationButtons: Sendable, Hashable {
    /// "Allow" and "Don't allow".
    case allow
    /// "Send" and "Don't send".
    case send
    /// "Save Draft" and "Don't save".
    case saveDraft
    /// A red "Delete" and "Don't delete".
    case delete
    /// "Add" and "Don't add".
    case add
    /// "Change" and "Don't change".
    case change
    /// "Create" and "Don't create".
    case create
    /// "Save" and "Don't save".
    case save
    /// A red "Remove" and "Don't remove": takes something out without deleting a whole item.
    case remove

    /// Whether the approve button is red and destructive.
    public var isDestructive: Bool { self == .delete || self == .remove }

    /// The approve button's title.
    public var approve: String {
        switch self {
        case .allow: DSString.resolve("confirmation.approve")
        case .send: DSString.resolve("confirmation.send")
        case .saveDraft: DSString.resolve("confirmation.saveDraft")
        case .delete: DSString.resolve("confirmation.delete")
        case .add: DSString.resolve("confirmation.add")
        case .change: DSString.resolve("confirmation.change")
        case .create: DSString.resolve("confirmation.create")
        case .save: DSString.resolve("confirmation.save")
        case .remove: DSString.resolve("confirmation.remove")
        }
    }

    /// The title of the button that leaves a confirmation: always "Cancel", in a navigation bar.
    public static var cancel: String { DSString.resolve("confirmation.cancel") }

    /// The deny button's title.
    public var deny: String {
        switch self {
        case .allow: DSString.resolve("confirmation.deny")
        case .send: DSString.resolve("confirmation.dontSend")
        case .saveDraft: DSString.resolve("confirmation.dontSave")
        case .delete: DSString.resolve("confirmation.dontDelete")
        case .add: DSString.resolve("confirmation.dontAdd")
        case .change: DSString.resolve("confirmation.dontChange")
        case .create: DSString.resolve("confirmation.dontCreate")
        case .save: DSString.resolve("confirmation.dontSaveFile")
        case .remove: DSString.resolve("confirmation.dontRemove")
        }
    }
}

/// A confirmation that shows what will happen as labeled fields, a text and a list, with the buttons pinned.
///
/// The fields (who it is to, the subject) stay on screen above the text, and the buttons stay at the bottom: only
/// the text and the list scroll, so a long message never pushes the recipients or the buttons out of reach, at any
/// text size. Everything is shown with `Text(verbatim:)`, so text from a message is never read as markdown or a link.
public struct ConfirmationDetailCard: View {
    private let title: String
    private let systemImage: String
    private let fields: [ConfirmationDetailField]
    private let bodyText: String?
    private let quotedTitle: String?
    private let quotedText: String?
    private let rows: [String]
    private let changes: [ChangesLine]
    private let reason: String?
    private let buttons: ConfirmationButtons
    private let allowsAlwaysAllow: Bool
    private let onApprove: (_ alwaysAllow: Bool) -> Void
    private let onDeny: () -> Void

    /// Creates a card.
    public init(
        title: String, systemImage: String, fields: [ConfirmationDetailField] = [], body: String? = nil,
        quotedTitle: String? = nil, quotedText: String? = nil, rows: [String] = [],
        changes: [ChangesLine] = [], asksBecauseOfUntrustedContent: Bool = false, buttons: ConfirmationButtons = .allow,
        allowsAlwaysAllow: Bool = false, onApprove: @escaping (_ alwaysAllow: Bool) -> Void,
        onDeny: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.fields = fields
        self.bodyText = body
        self.quotedTitle = quotedTitle
        self.quotedText = quotedText
        self.rows = rows
        self.changes = changes
        self.reason = asksBecauseOfUntrustedContent ? DSString.resolve("confirmation.reason.untrusted") : nil
        self.buttons = buttons
        self.allowsAlwaysAllow = allowsAlwaysAllow
        self.onApprove = onApprove
        self.onDeny = onDeny
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label {
                Text(verbatim: title)
            } icon: {
                Image(systemName: systemImage)
            }
            .font(.headline)
            .foregroundStyle(buttons.isDestructive ? Color.red : IBColor.brandTint)
            .accessibilityAddTraits(.isHeader)
            if !fields.isEmpty { fieldsView }
            if let reason {
                Label(reason, systemImage: "exclamationmark.shield")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("confirmation.reason")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    if !changes.isEmpty {
                        Text(DSString.resolve("changes.title")).font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                        ChangesView(changes)
                    }
                    if let bodyText, !bodyText.isEmpty {
                        Text(verbatim: bodyText).font(.body).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let quotedText {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text(verbatim: quotedTitle ?? DSString.resolve("confirmation.forwarded"))
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            Text(verbatim: quotedText).font(.callout).foregroundStyle(.secondary).textSelection(
                                .enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        Text(verbatim: row).font(.body).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(minHeight: Spacing.xl * 3)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .safeAreaInset(edge: .bottom) { buttonsView }
    }

    private var fieldsView: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: field.label).font(.subheadline).foregroundStyle(.secondary)
                    Text(verbatim: field.value).font(.body).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var buttonsView: some View {
        VStack(spacing: Spacing.s) {
            Button(role: buttons.isDestructive ? .destructive : nil) {
                onApprove(false)
            } label: {
                Text(verbatim: buttons.approve).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(buttons.isDestructive ? Color.red : IBColor.brandTint)
            .accessibilityIdentifier("confirmation.approve")
            Button(role: .cancel, action: onDeny) {
                Text(verbatim: buttons.deny).frame(maxWidth: .infinity)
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
        .padding(Spacing.l)
        .background(.bar)
    }
}

#Preview("Send with Bcc") {
    ConfirmationDetailCard(
        title: "Send email", systemImage: "paperplane",
        fields: [
            .init(label: "From", value: "me@icloud.com"),
            .init(label: "To", value: "ana@example.com, bruno@example.com"),
            .init(label: "Bcc", value: "boss@example.com"), .init(label: "Subject", value: "Dinner on Friday"),
        ], body: "Hi Ana,\n\nFriday works for me. Shall we say 8 pm?\n\nThanks!", asksBecauseOfUntrustedContent: true,
        buttons: .send, onApprove: { _ in }, onDeny: {})
}

#Preview("Forward with attachments, largest text") {
    ConfirmationDetailCard(
        title: "Forward email", systemImage: "paperplane",
        fields: [
            .init(label: "From", value: "me@icloud.com"), .init(label: "To", value: "bruno@example.com"),
            .init(label: "Subject", value: "Fwd: Booking"), .init(label: "Attachments", value: "booking.pdf (240 KB)"),
        ], body: "FYI", quotedText: "Ana <ana@example.com>\nBooking\n\nYour booking is confirmed.", buttons: .send,
        onApprove: { _ in }, onDeny: {}
    )
    .dynamicTypeSize(.accessibility5)
}

#Preview("Delete 3 messages") {
    ConfirmationDetailCard(
        title: "Delete 3 messages", systemImage: "trash",
        rows: ["Ana — Dinner on Friday (Dec 20)", "Bruno — Invoice (Dec 19)", "Carla — Hello (Dec 18)"],
        asksBecauseOfUntrustedContent: true, buttons: .delete, onApprove: { _ in }, onDeny: {})
}

#Preview("Save draft, long body") {
    ConfirmationDetailCard(
        title: "Save draft", systemImage: "square.and.pencil",
        fields: [.init(label: "To", value: "ana@example.com"), .init(label: "Subject", value: "Notes")],
        body: String(repeating: "A long paragraph of text. ", count: 400), buttons: .saveDraft, onApprove: { _ in },
        onDeny: {})
}
