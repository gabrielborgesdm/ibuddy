internal import IBuddyCore
internal import IBuddyDesignSystem
internal import SwiftUI
internal import UniformTypeIdentifiers

#if canImport(UIKit)
    internal import UIKit
#elseif canImport(AppKit)
    internal import AppKit
#endif

/// The full-height editor pushed from the review page.
///
/// Its one way out is Done, which returns to the review page: the action and Cancel are there, and the Changes are made
/// again from what was typed.
struct MarkdownEditorPage: View {
    @Binding var text: String
    let label: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MarkdownEditor(text: $text, label: label)
            .navigationTitle(label)
            .inlineTitle()
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "confirmForm.done", bundle: .module)) { dismiss() }
                        .accessibilityIdentifier("confirmForm.editor.done")
                }
            }
    }
}

/// What tapping Cancel does on the review page, and what the dialog it may open says.
enum CancelTap: Equatable {
    /// Nothing was edited: Cancel declines at once.
    case declines
    /// Something was edited: a dialog asks first, and nothing is declined until the user chooses Discard Changes.
    case asksToDiscard

    /// What Cancel does for a form that has or hasn't been edited.
    static func of(hasEdits: Bool) -> Self { hasEdits ? .asksToDiscard : .declines }

    static var title: String { String(localized: "confirmForm.discard.title", bundle: .module) }
    /// The destructive button.
    static var discard: String { String(localized: "confirmForm.discard", bundle: .module) }
    /// The button that goes back to the form.
    static var keepEditing: String { String(localized: "confirmForm.keepEditing", bundle: .module) }
}

/// What discarding an edited confirmation means, said by what the action would have done.
enum DiscardMessage {
    /// "Nothing will be added to Senhas." The subject is the first read-only line (the note); without it the message
    /// is the same without the place.
    static func text(for action: ConfirmationAction, subject: String?) -> String {
        func word(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: .module) }
        func named(_ key: String, generic: String.LocalizationValue) -> String {
            guard let subject, !subject.isEmpty else { return word(generic) }
            return String(format: String(localized: String.LocalizationValue(key), bundle: .module), subject)
        }
        switch action {
        case .add: return named("confirmForm.discard.add %@", generic: "confirmForm.discard.add")
        case .change: return named("confirmForm.discard.change %@", generic: "confirmForm.discard.change")
        case .save: return named("confirmForm.discard.save %@", generic: "confirmForm.discard.save")
        case .remove: return named("confirmForm.discard.remove %@", generic: "confirmForm.discard.remove")
        case .create: return word("confirmForm.discard.create")
        case .send: return word("confirmForm.discard.send")
        case .saveDraft: return word("confirmForm.discard.saveDraft")
        case .delete: return word("confirmForm.discard.delete")
        case .allow: return word("confirmForm.discard.allow")
        }
    }
}

/// One file: an icon, its whole name and size, and Remove.
///
/// VoiceOver reads one element with a Remove action.
struct FileRowView: View {
    let file: ConfirmationFormModel.FileRow
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            thumbnail
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(verbatim: file.name).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: detail).font(.footnote).foregroundStyle(
                    file.state == .failed ? Color.red : .secondary)
                if let extra = file.detail {
                    Label(extra, systemImage: "location.fill").font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Spacing.s)
            if file.state == .preparing { ProgressView().accessibilityHidden(true) }
            if file.isRemovable {
                Button(action: onRemove) {
                    Image(systemName: "minus.circle.fill").foregroundStyle(Color.red)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(format: String(localized: "confirmForm.remove", bundle: .module), file.name))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([file.name, detail] + [file.detail].compactMap { $0 }).joined(separator: ", "))
        .accessibilityActions {
            if file.isRemovable {
                Button(String(localized: "confirmForm.removeAction", bundle: .module), action: onRemove)
            }
        }
    }

    /// The file's picture when it has one (a photo to save), otherwise its symbol.
    @ViewBuilder private var thumbnail: some View {
        if let image = Self.image(file.thumbnail) {
            image.resizable().scaledToFill()
                .frame(width: Spacing.xl * 2, height: Spacing.xl * 2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: icon).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private static func image(_ data: Data?) -> Image? {
        guard let data else { return nil }
        #if canImport(UIKit)
            return UIImage(data: data).map(Image.init(uiImage:))
        #else
            return NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }

    private var icon: String {
        switch file.state {
        case .failed: "exclamationmark.triangle"
        default:
            UTType(filenameExtension: (file.name as NSString).pathExtension)?.conforms(to: .image) == true
                ? "photo" : "doc"
        }
    }

    private var detail: String {
        switch file.state {
        case .preparing: String(localized: "confirmForm.preparing", bundle: .module)
        case .failed: String(localized: "confirmForm.failed", bundle: .module)
        case .ready:
            ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
                + (file.isFromOriginal ? " · " + String(localized: "confirmForm.fromOriginal", bundle: .module) : "")
        }
    }
}
