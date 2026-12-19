internal import IBuddyDesignSystem
internal import SwiftUI

#if os(iOS)
    internal import UIKit
#endif

/// A message's text in a sheet, where any part of it can be selected and copied.
///
/// The long-press menu of a message opens it with **Select Text**. The text follows Dynamic Type and scrolls when
/// it is long.
struct SelectTextSheet: View {
    /// The text a sheet shows, so the conversation can present one with `sheet(item:)`.
    struct Content: Identifiable {
        let id = UUID()
        let text: String
    }

    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableText(text: text)
                .navigationTitle(String(localized: "chat.selectText.title", bundle: .module))
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "chat.selectText.done", bundle: .module)) { dismiss() }
                            .accessibilityIdentifier("selectText.done")
                    }
                }
        }
        .accessibilityIdentifier("selectText.sheet")
    }
}

#if os(iOS)
    /// Text that can be selected in part: a read-only text view.
    ///
    /// SwiftUI's text selection on iOS takes the whole text at once, so this is a UIKit text view.
    private struct SelectableText: UIViewRepresentable {
        let text: String

        func makeUIView(context _: Context) -> UITextView {
            let view = UITextView()
            view.isEditable = false
            view.isSelectable = true
            view.backgroundColor = .clear
            view.font = .preferredFont(forTextStyle: .body)
            view.adjustsFontForContentSizeCategory = true
            view.textColor = .label
            view.textContainerInset = UIEdgeInsets(
                top: Spacing.m, left: Spacing.m, bottom: Spacing.m, right: Spacing.m)
            view.accessibilityIdentifier = "selectText.text"
            return view
        }

        func updateUIView(_ view: UITextView, context _: Context) {
            if view.text != text { view.text = text }
        }
    }
#else
    /// Text that can be selected in part.
    private struct SelectableText: View {
        let text: String

        var body: some View {
            ScrollView {
                Text(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing.m)
            }
        }
    }
#endif
