internal import IBuddyCore
internal import IBuddyDesignSystem
internal import PhotosUI
internal import SwiftUI
internal import UniformTypeIdentifiers

#if canImport(UIKit)
    internal import UIKit
#elseif canImport(AppKit)
    internal import AppKit
#endif

/// An editable confirmation, such as an email before it is sent: the fields, the text and the files, in a form.
///
/// The approve button and Cancel sit in the navigation bar, so they stay on screen at every text size and with the
/// keyboard up, on the review page and on the full-height editor pushed from it. The sheet opens without focus: it is a confirmation first, and the keyboard must not hide the message.
/// Everything the tool sent is shown with `Text(verbatim:)` or in a field, never as markdown or a link.
struct ConfirmationFormSheet: View {
    let request: ConfirmationRequest
    let details: ConfirmationDetails
    @State private var model: ConfirmationFormModel
    let onApprove: (_ edits: ConfirmationEdits?, _ alwaysAllow: Bool) -> Void
    let onDeny: () -> Void

    init(
        request: ConfirmationRequest, details: ConfirmationDetails, model: ConfirmationFormModel,
        onApprove: @escaping (_ edits: ConfirmationEdits?, _ alwaysAllow: Bool) -> Void, onDeny: @escaping () -> Void
    ) {
        self.request = request
        self.details = details
        _model = State(initialValue: model)
        self.onApprove = onApprove
        self.onDeny = onDeny
    }

    @FocusState private var focus: String?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var approved = false
    @State private var asksToDiscard = false

    private var buttons: ConfirmationButtons { ConfirmationSheetContent.buttons(for: request) }

    var body: some View {
        NavigationStack {
            Form {
                if request.reason == .untrustedContent {
                    Section {
                        Label(ConfirmationText.untrustedReason, systemImage: "exclamationmark.shield")
                            .font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("confirmation.reason")
                    }
                }
                addressSection
                if let subject = field(kind: .line) {
                    Section { lineField(subject) }
                }
                if showsFilesFirst { filesSection }
                if !model.changes.isEmpty { changesSection }
                if let text = field(kind: .text) {
                    Section {
                        TextField(text.label, text: binding(text.key), axis: .vertical)
                            .lineLimit(6...)
                            .focused($focus, equals: text.key)
                            .accessibilityLabel(text.label)
                            .accessibilityIdentifier("confirmForm.\(text.key)")
                    } header: {
                        Text(verbatim: text.label)
                    }
                }
                if let markdown = field(kind: .markdown) { markdownSection(markdown) }
                if let quoted = details.quoted {
                    Section {
                        Text(verbatim: quoted.text).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } header: {
                        Text(verbatim: quoted.title)
                    }
                }
                if !showsFilesFirst { filesSection }
                if request.allowsAlwaysAllow {
                    Section {
                        Button(
                            String(
                                format: String(localized: "confirmForm.alwaysAllow", bundle: .module), buttons.approve)
                        ) {
                            approve(alwaysAllow: true)
                        }
                        .disabled(model.block != nil)
                    }
                }
            }
            .navigationTitle(request.title ?? request.summary)
            .inlineTitle()
            .toolbar { reviewBar }
            .onChange(of: focus) { old, _ in if let old { model.leave(old) } }
            // Back from the editor: the preview is made again from what was typed.
            .onAppear { model.refreshPreview() }
            .navigationDestination(for: String.self) { key in
                if let field = field(kind: .markdown), field.key == key {
                    MarkdownEditorPage(text: binding(key), label: field.label)
                }
            }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $photoItems, maxSelectionCount: 5, matching: .images)
        .onChange(of: photoItems) { _, items in addPhotos(items) }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            model.addFiles(result)
        }
        // Once something is edited, a swipe can't throw it away. Without edits a swipe still declines.
        .interactiveDismissDisabled(model.interactiveDismissIsDisabled)
        .sensoryFeedback(.success, trigger: approved)
        .onDisappear { model.cancelAll() }
    }

    /// Cancel and the action, in the bar of the review page.
    ///
    /// Cancel asks first once the user has edited something; the question hangs off the button, and says what won't
    /// happen.
    @ToolbarContentBuilder private var reviewBar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(ConfirmationButtons.cancel, role: .cancel) {
                switch CancelTap.of(hasEdits: model.hasEdits) {
                case .asksToDiscard: asksToDiscard = true
                case .declines: onDeny()
                }
            }
            .accessibilityIdentifier("confirmation.deny")
            .confirmationDialog(
                CancelTap.title, isPresented: $asksToDiscard,
                titleVisibility: .visible
            ) {
                Button(CancelTap.discard, role: .destructive) { onDeny() }
                Button(CancelTap.keepEditing, role: .cancel) {}
            } message: {
                Text(verbatim: DiscardMessage.text(for: request.action, subject: model.form.readOnly.first?.value))
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(buttons.approve, role: buttons.isDestructive ? .destructive : nil) { approve(alwaysAllow: false) }
                .disabled(model.block != nil)
                .tint(buttons.isDestructive ? Color.red : nil)
                .accessibilityHint(model.blockText ?? "")
                .accessibilityIdentifier("confirmation.approve")
        }
    }

    /// A form with a Markdown field and a file (a saved photo) shows the file before the text.
    private var showsFilesFirst: Bool { field(kind: .markdown) != nil }

    // MARK: Sections

    private var changesSection: some View {
        Section {
            ChangesView(model.changes.map(ChangesLine.init))
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        } header: {
            Text("confirmForm.changes", bundle: .module)
        }
    }

    /// The text, read-only, with Edit Text: the editor is a page of its own, never a scrolling editor in a form.
    private func markdownSection(_ field: ConfirmationForm.Field) -> some View {
        Section {
            // The text is shown with what can't be seen made visible; the editor keeps it as it is.
            Text(verbatim: Self.shownText(model.value(field.key)))
                .font(.body.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("confirmForm.\(field.key)")
            NavigationLink(value: field.key) {
                Label(String(localized: "confirmForm.editText", bundle: .module), systemImage: "square.and.pencil")
            }
            .accessibilityIdentifier("confirmForm.edit.\(field.key)")
        } header: {
            Text(verbatim: field.label)
        }
    }

    /// The read-only text as the review page shows it: what can't be seen or can mislead (control, bidirectional and
    /// zero-width characters) shows as `⟨U+XXXX⟩`.
    ///
    /// The editor keeps the text as it is.
    static func shownText(_ text: String) -> String { IBVisibleText.escaping(text, keepingLineBreaks: true) }

    private var addressSection: some View {
        Section {
            ForEach(model.form.readOnly, id: \.self) { line in
                LabeledContent {
                    Text(verbatim: line.value).foregroundStyle(.secondary)
                } label: {
                    Text(verbatim: line.label)
                }
            }
            ForEach(shownAddressFields) { field in addressField(field) }
            if !model.showsCopies, model.form.fields.contains(where: { $0.kind == .addresses && !$0.isRequired }) {
                Button(String(localized: "confirmForm.ccBcc", bundle: .module)) { model.showsCopies = true }
            }
        }
    }

    private func addressField(_ field: ConfirmationForm.Field) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            LabeledContent {
                TextField(field.label, text: binding(field.key), axis: .vertical)
                    .plainTextEntry(.email)
                    .submitLabel(.next)
                    .focused($focus, equals: field.key)
                    .accessibilityLabel(field.label)
                    .accessibilityIdentifier("confirmForm.\(field.key)")
            } label: {
                Text(verbatim: field.label)
            }
            if let error = model.error(for: field.key) {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(Color.red)
                    .accessibilityIdentifier("confirmForm.error.\(field.key)")
            }
        }
    }

    private func lineField(_ field: ConfirmationForm.Field) -> some View {
        LabeledContent {
            TextField(field.label, text: binding(field.key), axis: .vertical)
                .submitLabel(.next)
                .focused($focus, equals: field.key)
                .accessibilityLabel(field.label)
                .accessibilityIdentifier("confirmForm.\(field.key)")
        } label: {
            Text(verbatim: field.label)
        }
    }

    @ViewBuilder private var filesSection: some View {
        if !model.shownFiles.isEmpty || model.form.allowsAddingFiles { filesRows }
    }

    private var filesRows: some View {
        Section {
            ForEach(model.shownFiles) { file in
                FileRowView(file: file) { model.remove(file.id) }
            }
            .onDelete { offsets in
                let ids = offsets.map { model.shownFiles[$0] }.filter(\.isRemovable).map(\.id)
                ids.forEach(model.remove)
            }
            if model.form.allowsAddingFiles {
                Button {
                    showsPhotos = true
                } label: {
                    Label(String(localized: "confirmForm.addPhoto", bundle: .module), systemImage: "photo.on.rectangle")
                }
                Button {
                    showsFiles = true
                } label: {
                    Label(String(localized: "confirmForm.addFile", bundle: .module), systemImage: "doc.badge.plus")
                }
            }
        } header: {
            Text("confirmForm.attachments", bundle: .module)
        } footer: {
            if let text = model.blockText {
                Text(verbatim: text).accessibilityIdentifier("confirmForm.block")
            }
        }
    }

    // MARK: Helpers

    private var shownAddressFields: [ConfirmationForm.Field] {
        model.form.fields.filter { $0.kind == .addresses && ($0.isRequired || model.showsCopies) }
    }

    private func field(kind: ConfirmationForm.Field.Kind) -> ConfirmationForm.Field? {
        model.form.fields.first { $0.kind == kind }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { model.value(key) }, set: { model.set(key, $0) })
    }

    private func approve(alwaysAllow: Bool) {
        guard model.block == nil else { return }
        approved = true
        onApprove(model.hasEdits ? model.edits : nil, alwaysAllow)
    }

    private func addPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photoItems = []
        for (index, item) in items.enumerated() {
            let type = item.supportedContentTypes.first ?? .image
            let name =
                String(localized: "confirmForm.photoName", bundle: .module)
                + (items.count > 1 ? " \(index + 1)" : "") + "." + (type.preferredFilenameExtension ?? "jpg")
            model.add(name: name, type: type) { try await item.loadTransferable(type: Data.self) }
        }
    }
}
