internal import IBuddyDesignSystem
public import IBuddyPluginSDK
public import SwiftUI

/// A conversation: its messages, the cards tools produced, and the composer.
public struct ChatView: View {
    @Bindable private var model: ChatModel
    private let renderers: [any ResultRenderer]
    private let onAction: (ToolAction) -> Void
    private let autofocus: Bool

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - model: The conversation.
    ///   - renderers: What plugins draw for their attachments.
    ///   - autofocus: Whether the keyboard comes up as soon as the view appears, as it does for a new conversation.
    ///   - onAction: Called when the user taps a button next to a card, such as "Open Settings".
    public init(
        model: ChatModel, renderers: [any ResultRenderer] = [], autofocus: Bool = false,
        onAction: @escaping (ToolAction) -> Void = { _ in }
    ) {
        self.model = model
        self.renderers = renderers
        self.autofocus = autofocus
        self.onAction = onAction
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.m) {
                ForEach(model.items) { item in
                    row(for: item)
                }
            }
            .padding(Spacing.l)
        }
        // Keep the newest message at the bottom, in view. Three things move it: the first layout, the content
        // growing (a message arrives or an answer streams in), and the visible area changing, as it does when
        // the keyboard comes up or its height changes. A third-party keyboard changes it after the first message.
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .defaultScrollAnchor(.bottom, for: .alignment)
        .overlay {
            if model.items.isEmpty {
                EmptyState(
                    title: String(localized: "chat.empty.title", bundle: .module),
                    message: String(localized: "chat.empty.message", bundle: .module),
                    systemImage: "bubble.left.and.bubble.right")
            }
        }
        .safeAreaInset(edge: .bottom) {
            Composer(
                text: $model.draft, isStreaming: model.isStreaming, autofocus: autofocus, onSend: model.send,
                onStop: model.stop
            )
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
        }
    }

    @ViewBuilder
    private func row(for item: ChatItem) -> some View {
        switch item.content {
        case .user(let text):
            MessageBubble(author: .user, text: text)
        case .assistant(let text):
            VStack(alignment: .leading, spacing: Spacing.xs) {
                MessageBubble(author: .assistant) { StreamingText(text, isStreaming: item.state == .streaming) }
                if item.state == .stopped {
                    Text("chat.stopped", bundle: .module).font(.caption).foregroundStyle(.secondary)
                }
            }
        case .attachments(let attachments, let actions):
            AttachmentHost(attachments: attachments, actions: actions, renderers: renderers, onAction: onAction)
        case .error(let message):
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label(message, systemImage: "exclamationmark.triangle").font(.callout)
                if model.canRetry {
                    Button(String(localized: "chat.retry", bundle: .module), action: model.retry)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("chat.retry")
                }
            }
        }
    }
}
