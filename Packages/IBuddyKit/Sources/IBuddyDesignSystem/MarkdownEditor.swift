public import SwiftUI

/// Edits Markdown: a monospaced text editor with light syntax styling, a toolbar above the keyboard that inserts plain
/// Markdown, and a switch to see the text formatted.
///
/// It fills the space it is given, so push it as a full page (a sheet's `NavigationStack`), never inside a scrolling
/// form. The text scrolls inside it and scales with Dynamic Type. Headings and bold are bold; markers, tags and links
/// are tinted; code is secondary; the size never changes (``MarkdownSyntaxStyler``). Autocorrect is off, so smart
/// quotes and dashes don't rewrite Markdown. The Formatted view shows links as styled text that opens nothing, and
/// images as placeholders with their name. Undo and redo survive the switch.
public struct MarkdownEditor: View {
    /// What the editor shows.
    public enum Mode: String, Sendable, Hashable, CaseIterable {
        /// The Markdown source, editable.
        case markdown
        /// The text rendered, read-only.
        case formatted
    }

    @Binding private var text: String
    private let label: String
    @State private var mode: Mode = .markdown
    /// Owned here, above the switch, so the history and the selection survive going to Formatted and back.
    @State private var model: MarkdownEditorModel

    /// Creates an editor.
    ///
    /// - Parameters:
    ///   - text: The Markdown.
    ///   - label: What VoiceOver reads for the text, such as "Text to add".
    public init(text: Binding<String>, label: String) {
        _text = text
        self.label = label
        _model = State(initialValue: MarkdownEditorModel(text: text.wrappedValue))
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker(DSString.resolve("markdownEditor.mode"), selection: $mode) {
                Text(DSString.resolve("markdownEditor.markdown")).tag(Mode.markdown)
                Text(DSString.resolve("markdownEditor.formatted")).tag(Mode.formatted)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .accessibilityIdentifier("markdownEditor.mode")
            switch mode {
            case .markdown:
                MarkdownSourceView(model: model, label: label)
                    .accessibilityIdentifier("markdownEditor.text")
            case .formatted:
                ScrollView {
                    MarkdownText(MarkdownSyntax.formatted(model.text), opensLinks: false)
                        .padding(Spacing.l)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("markdownEditor.formatted")
            }
        }
        // What was typed, or inserted, or undone, reaches the caller's text.
        .onChange(of: model.attributed) {
            model.textDidChange()
            if text != model.text { text = model.text }
        }
    }
}

/// The attributes the editor keeps: a font and a color, nothing else.
///
/// Whatever else arrives with pasted text is dropped, and the font and color are set again from the Markdown by
/// ``MarkdownSyntaxStyler``.
private struct MarkdownEditorAttributes: AttributeScope {
    let font: AttributeScopes.SwiftUIAttributes.FontAttribute
    let foregroundColor: AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute
}

/// The Markdown source: a monospaced `TextEditor` with light syntax styling and a toolbar above the keyboard.
struct MarkdownSourceView: View {
    let model: MarkdownEditorModel
    let label: String
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        TextEditor(text: $model.attributed, selection: $model.selection)
            .attributedTextFormattingDefinition(MarkdownEditorAttributes.self)
            .font(.body.monospaced())
            .focused($focused)
            // Autocorrect off also turns off smart quotes and dashes, which follow it: `--` and `"` stay as typed.
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .padding(.horizontal, Spacing.s)
            .accessibilityLabel(label)
            .accessibilityHint(DSString.resolve("markdownEditor.hint"))
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) { keyboardBar }
            }
    }

    /// The buttons scroll sideways; Done stays pinned after them.
    private var keyboardBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    formatButton(.heading, "textformat.size", "markdownEditor.heading")
                    formatButton(.bold, "bold", "markdownEditor.bold")
                    formatButton(.italic, "italic", "markdownEditor.italic")
                    formatButton(.list, "list.bullet", "markdownEditor.list")
                    formatButton(.checkbox, "checkmark.square", "markdownEditor.checkbox")
                    formatButton(.link, "link", "markdownEditor.link")
                    button("arrow.uturn.backward", "markdownEditor.undo", enabled: model.canUndo) { model.undo() }
                    button("arrow.uturn.forward", "markdownEditor.redo", enabled: model.canRedo) { model.redo() }
                }
            }
            Button(DSString.resolve("markdownEditor.done")) { focused = false }
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: 44)
                .accessibilityIdentifier("markdownEditor.done")
        }
    }

    private func formatButton(_ format: MarkdownFormat, _ symbol: String, _ key: String.LocalizationValue) -> some View
    {
        button(symbol, key, enabled: true) {
            model.apply(format)
            focused = true
        }
    }

    private func button(
        _ symbol: String, _ key: String.LocalizationValue, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(minWidth: 44, minHeight: 44)
        }
        .disabled(!enabled)
        .accessibilityLabel(DSString.resolve(key))
        .accessibilityIdentifier("markdownEditor.\(symbol)")
    }
}

private struct MarkdownEditorPreview: View {
    @State private var text: String

    init(text: String) { _text = State(initialValue: text) }

    var body: some View {
        NavigationStack {
            MarkdownEditor(text: $text, label: "Text to add")
                .navigationTitle("Text")
                .toolbarTitleDisplayMode(.inline)
        }
    }
}

#Preview("Markdown editor") {
    MarkdownEditorPreview(
        text:
            "# Lisbon trip\n\n- [ ] Renew passport\n- [x] Book **flights**\n\nSee [the hotel](https://example.com) and `code`.\n"
    )
}

#Preview("Markdown editor, largest text, dark") {
    MarkdownEditorPreview(text: (1...200).map { "- [ ] Line \($0) of the list" }.joined(separator: "\n"))
        .dynamicTypeSize(.accessibility5)
        .preferredColorScheme(.dark)
}
