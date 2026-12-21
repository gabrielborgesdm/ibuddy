internal import IBuddyCore
internal import IBuddyDesignSystem
internal import SwiftUI

/// The notes, files and web pages a turn cited, each once, in the order the answer first cited them.
///
/// Notes come first when there are both.
///
/// Tapping one opens it in the default browser. The sheet stays open, so the user comes back to the list. It
/// loads nothing from the web to show the list.
struct SourcesSheet: View {
    let sources: [SourceItem]
    let onClose: () -> Void
    /// How a cited note or file is opened, inside this sheet.
    ///
    /// Without it a note's row does nothing.
    var preview: Preview?
    @State private var opened: OpenedSource?
    @Environment(\.openURL) private var openURL

    /// What opening a note or a file in this sheet needs.
    struct Preview {
        let previewer: any NotePreviewing
        let openInApp: (URL) async -> Bool
        /// The citation the conversation holds under a source id.
        let citation: (String) -> NoteCitation?
        let onOpenSources: () -> Void
    }

    /// The list a sheet shows, identified by its addresses.
    struct Shown: Identifiable {
        let items: [SourceItem]
        var id: [URL] { items.map(\.url) }
    }

    /// What tapping a row does: hands the cited address, unchanged, to `openURL`, so the default browser opens it.
    static func open(_ source: SourceItem, with openURL: OpenURLAction) {
        openURL(source.url)
    }

    /// What tapping a row does.
    enum Tap: Equatable {
        /// A note or a file opens in a preview inside the sheet.
        case preview(NoteCitation)
        /// A page opens at its address, outside IBuddy.
        case address(URL)
        /// A note the conversation no longer holds, or a sheet without a preview: nothing.
        case nothing
    }

    /// What a tap on `source` does, given how the conversation looks up a citation.
    static func tap(on source: SourceItem, citation: ((String) -> NoteCitation?)?) -> Tap {
        guard let id = source.sourceID else { return .address(source.url) }
        return citation?(id).map(Tap.preview) ?? .nothing
    }

    private func row(_ source: SourceItem) -> some View {
        SourceRow(source) {
            switch Self.tap(on: source, citation: preview?.citation) {
            case .preview(let citation): opened = OpenedSource(citation: citation)
            case .address: Self.open(source, with: openURL)
            case .nothing: break
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let notes = sources.filter { $0.kind != .web }
                let pages = sources.filter { $0.kind == .web }
                if notes.isEmpty || pages.isEmpty {
                    ForEach(sources) { row($0) }
                } else {
                    Section(String(localized: "chat.sources.notes", bundle: .module)) {
                        ForEach(notes) { row($0) }
                    }
                    Section(String(localized: "chat.sources.web", bundle: .module)) {
                        ForEach(pages) { row($0) }
                    }
                }
            }
            // The note opens inside the sheet and its back button returns to the list, so the sheet isn't closed and
            // opened again.
            .navigationDestination(item: $opened) { source in
                if let preview {
                    PushedNotePreview(
                        citation: source.citation, previewer: preview.previewer, openInApp: preview.openInApp,
                        onOpenSources: preview.onOpenSources)
                }
            }
            .navigationTitle(String(localized: "chat.sources.title", bundle: .module))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close, action: onClose)
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Opaque, so the conversation doesn't show through the sheet's glass behind the rows' text.
        #if os(iOS)
            .presentationBackground(Color(uiColor: .systemGroupedBackground))
        #endif
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("chat.sources")
    }
}

/// A note or file pushed inside the Sources sheet.
///
/// Its model is made once for the source that was opened.
struct PushedNotePreview: View {
    @State private var model: NotePreviewModel
    private let openInApp: (URL) async -> Bool
    private let onOpenSources: () -> Void

    init(
        citation: NoteCitation, previewer: any NotePreviewing, openInApp: @escaping (URL) async -> Bool,
        onOpenSources: @escaping () -> Void
    ) {
        _model = State(initialValue: NotePreviewModel(citation: citation, previewer: previewer))
        self.openInApp = openInApp
        self.onOpenSources = onOpenSources
    }

    var body: some View {
        NotePreviewScreen(model: model, openInApp: openInApp, onOpenSources: onOpenSources)
    }
}
