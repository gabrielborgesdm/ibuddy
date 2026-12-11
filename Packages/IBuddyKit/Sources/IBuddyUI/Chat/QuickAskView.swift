internal import IBuddyDesignSystem
public import IBuddyPluginSDK
public import SwiftUI

/// The panel the Action Button and Siri's "Ask IBuddy" open: the latest answer and a focused composer.
public struct QuickAskView: View {
    @Bindable private var model: ChatModel
    private let renderers: [any ResultRenderer]
    private let onAction: (ToolAction) -> Void

    /// Creates the view.
    public init(
        model: ChatModel, renderers: [any ResultRenderer] = [], onAction: @escaping (ToolAction) -> Void = { _ in }
    ) {
        self.model = model
        self.renderers = renderers
        self.onAction = onAction
    }

    public var body: some View {
        VStack(spacing: Spacing.m) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ForEach(latest) { item in
                        switch item.content {
                        case .assistant(let text):
                            StreamingText(text, isStreaming: item.state == .streaming)
                        case .attachments(let attachments, let actions):
                            AttachmentHost(
                                attachments: attachments, actions: actions, renderers: renderers, onAction: onAction)
                        case .error(let message):
                            Label(message, systemImage: "exclamationmark.triangle").font(.callout)
                            if model.canRetry {
                                Button(String(localized: "chat.retry", bundle: .module), action: model.retry)
                                    .buttonStyle(.bordered)
                            }
                        case .user: EmptyView()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Composer(
                text: $model.draft, isStreaming: model.isStreaming, autofocus: true, onSend: model.send,
                onStop: model.stop)
        }
        .padding(Spacing.l)
    }

    /// What came after the last question.
    private var latest: [ChatItem] {
        guard let question = model.items.lastIndex(where: { if case .user = $0.content { true } else { false } })
        else { return [] }
        return Array(model.items[(question + 1)...])
    }
}
