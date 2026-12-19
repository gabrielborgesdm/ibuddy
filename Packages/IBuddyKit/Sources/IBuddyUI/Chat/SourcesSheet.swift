internal import IBuddyDesignSystem
internal import SwiftUI

/// The web pages a turn cited, each once, in the order the answer first cited them.
///
/// Tapping one opens it in the default browser. The sheet stays open, so the user comes back to the list. It
/// loads nothing from the web to show the list.
struct SourcesSheet: View {
    let sources: [SourceItem]
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL

    /// The list a sheet shows, identified by its addresses.
    struct Shown: Identifiable {
        let items: [SourceItem]
        var id: [URL] { items.map(\.url) }
    }

    /// What tapping a row does: hands the cited address, unchanged, to `openURL`, so the default browser opens it.
    static func open(_ source: SourceItem, with openURL: OpenURLAction) {
        openURL(source.url)
    }

    var body: some View {
        NavigationStack {
            List(sources) { source in
                SourceRow(source) { Self.open(source, with: openURL) }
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
