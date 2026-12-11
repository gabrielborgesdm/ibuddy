public import SwiftUI

/// The text field and the send button, which becomes a stop button while an answer streams in.
public struct Composer: View {
    @Binding private var text: String
    private let isStreaming: Bool
    private let onSend: () -> Void
    private let onStop: () -> Void
    private let autofocus: Bool
    @FocusState private var isFocused: Bool

    /// Creates a composer.
    ///
    /// - Parameters:
    ///   - text: What the user is typing.
    ///   - isStreaming: Whether an answer is coming in. The send button becomes a stop button.
    ///   - autofocus: Whether the text field takes focus as soon as the composer appears.
    ///   - onSend: Called when the user sends the text.
    ///   - onStop: Called when the user stops the answer.
    public init(
        text: Binding<String>, isStreaming: Bool, autofocus: Bool = false, onSend: @escaping () -> Void,
        onStop: @escaping () -> Void
    ) {
        self.autofocus = autofocus
        _text = text
        self.isStreaming = isStreaming
        self.onSend = onSend
        self.onStop = onStop
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var body: some View {
        HStack(alignment: .bottom, spacing: Spacing.s) {
            TextField(DSString.resolve("composer.placeholder"), text: $text, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .padding(.vertical, Spacing.s)
                .focused($isFocused)
                .accessibilityLabel(DSString.resolve("composer.placeholder"))
                .accessibilityIdentifier("composer.field")
            Button(action: isStreaming ? onStop : onSend) {
                Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .tint(IBColor.brandTint)
            .disabled(!isStreaming && !canSend)
            .accessibilityLabel(DSString.resolve(isStreaming ? "composer.stop" : "composer.send"))
            .accessibilityIdentifier(isStreaming ? "composer.stop" : "composer.send")
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.xs)
        .ibSurface(in: RoundedRectangle(cornerRadius: Radius.bubble))
        .task { if autofocus { isFocused = true } }
    }
}
