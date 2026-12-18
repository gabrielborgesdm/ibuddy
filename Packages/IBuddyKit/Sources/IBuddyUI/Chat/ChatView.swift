internal import AuthenticationServices
internal import IBuddyDesignSystem
public import IBuddyPluginSDK
public import SwiftUI

/// A conversation: its messages, the cards tools produced, and the composer.
public struct ChatView: View {
    @Bindable private var model: ChatModel
    private let renderers: [any ResultRenderer]
    private let onAction: (ToolAction) -> Void
    private let autofocus: Bool
    private let dictation: DictationModel?
    private let openProviderSettings: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - model: The conversation.
    ///   - renderers: What plugins draw for their attachments.
    ///   - autofocus: Whether the keyboard comes up as soon as the view appears, as it does for a new conversation.
    ///   - dictation: Speaking a message into the composer, or `nil` for a composer without a mic.
    ///   - onAction: Called when the user taps a button next to a card, such as "Open Settings".
    ///   - openProviderSettings: Opens Settings → Providers, for a warning that needs something set up.
    public init(
        model: ChatModel, renderers: [any ResultRenderer] = [], autofocus: Bool = false,
        dictation: DictationModel? = nil, onAction: @escaping (ToolAction) -> Void = { _ in },
        openProviderSettings: @escaping () -> Void = {}
    ) {
        self.openProviderSettings = openProviderSettings
        self.model = model
        self.dictation = dictation
        self.renderers = renderers
        self.autofocus = autofocus
        self.onAction = onAction
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.m) {
                if model.staysOnDevice {
                    Label(String(localized: "chat.staysOnDevice", bundle: .module), systemImage: "iphone")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("chat.staysOnDevice")
                }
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
            ChatComposer(model: model, autofocus: autofocus, dictation: dictation)
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.s)
        }
        .task(id: dictation.map(ObjectIdentifier.init)) { await dictation?.load() }
        .onDisappear {
            guard let dictation else { return }
            Task { await dictation.stop() }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { dictation?.didEnterBackground() } }
        .sheet(
            isPresented: Binding(get: { model.showsWelcome }, set: { if !$0 { model.dismissWelcome() } })
        ) {
            ChatGPTWelcomeSheet(
                onManageUsage: { model.manageUsageFromWelcome() },
                onContinue: { Task { await model.continueFromWelcome() } })
        }
        .sheet(
            isPresented: Binding(
                get: { dictation?.isPickerPresented ?? false }, set: { dictation?.isPickerPresented = $0 })
        ) {
            if let dictation { DictationLanguagePicker(model: dictation) }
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
        case .stop(let card):
            ProviderStopCard(
                card: card,
                actions: ProviderStopActions(
                    answerWithOffer: { model.answerWithOffer(item.id) }, retry: { model.retryStop(item.id) },
                    manageUsage: { model.manageUsage(item.id) },
                    signIn: {
                        let present = ChatGPTSettingsModel.presenter(for: webAuthenticationSession)
                        Task { await model.signIn(item.id, using: present) }
                    }, openSettings: openProviderSettings))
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

/// The composer, in a view of its own.
///
/// The microphone level and the live words change many times a second. Only this view reads them, so only it
/// redraws, not the conversation above it.
private struct ChatComposer: View {
    @Bindable var model: ChatModel
    let autofocus: Bool
    let dictation: DictationModel?

    var body: some View {
        Composer(
            text: $model.draft, isStreaming: model.isStreaming, autofocus: autofocus,
            dictation: dictation?.composerDictation(),
            onSend: {
                if let dictation { dictation.send() } else { model.send() }
            }, onStop: model.stop
        )
    }
}
