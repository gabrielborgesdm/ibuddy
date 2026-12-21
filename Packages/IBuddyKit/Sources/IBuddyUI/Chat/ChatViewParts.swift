internal import IBuddyAgent
internal import IBuddyCore
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK
internal import QuickLook
public import SwiftUI

/// The note or file that is open, as something a sheet can be presented for.
struct OpenedSource: Identifiable, Hashable {
    let citation: NoteCitation
    var id: String { citation.id }
}

/// A note or file in a sheet of its own.
///
/// The preview's model is made once for each source opened: the sheet's state outlives the view being rebuilt while the
/// conversation changes behind it.
struct OpenedNotePreview: View {
    @State private var model: NotePreviewModel
    private let openInApp: (URL) async -> Bool
    private let onOpenSources: () -> Void
    private let onClose: () -> Void

    init(
        citation: NoteCitation, previewer: any NotePreviewing, openInApp: @escaping (URL) async -> Bool,
        onOpenSources: @escaping () -> Void, onClose: @escaping () -> Void
    ) {
        _model = State(initialValue: NotePreviewModel(citation: citation, previewer: previewer))
        self.openInApp = openInApp
        self.onOpenSources = onOpenSources
        self.onClose = onClose
    }

    var body: some View {
        NotePreviewSheet(model: model, openInApp: openInApp, onOpenSources: onOpenSources, onClose: onClose)
    }
}

/// A line under a message that says how much of a file the model read.
struct TruncationNote: View {
    let notice: TruncationNotice

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(Self.lines(for: notice), id: \.self) { Text($0) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .multilineTextAlignment(.trailing)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.truncated")
    }

    /// What the note says: how much of each file was read, then the model that can read more, if any.
    static func lines(for notice: TruncationNotice) -> [String] {
        var lines = notice.files.map { file in
            String(
                format: String(localized: "chat.truncated.file", bundle: .module), file.filename,
                file.includedCharacters.formatted(), file.totalCharacters.formatted())
        }
        if let larger = notice.largerModelName {
            lines.append(String(format: String(localized: "chat.truncated.larger", bundle: .module), larger))
        }
        return lines
    }
}
