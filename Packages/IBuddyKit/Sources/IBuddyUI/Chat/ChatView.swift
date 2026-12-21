internal import AuthenticationServices
internal import IBuddyAgent
internal import IBuddyCore
internal import IBuddyDesignSystem
public import IBuddyPluginSDK
internal import QuickLook
public import SwiftUI

/// A conversation: its messages, the cards tools produced, and the composer.
public struct ChatView: View {
    @Bindable private var model: ChatModel
    private let renderers: [any ResultRenderer]
    private let onAction: (ToolAction) -> Void
    private let autofocus: Bool
    private let dictation: DictationModel?
    private let sent: SentAttachmentLoader
    private let openProviderSettings: () -> Void
    @State private var isAtBottom = true
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var preview: URL?
    @State private var selectingText: SelectTextSheet.Content?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - model: The conversation.
    ///   - renderers: What plugins draw for their attachments.
    ///   - autofocus: Whether the keyboard comes up as soon as the view appears, as it does for a new conversation.
    ///   - dictation: Speaking a message into the composer, or `nil` for a composer without a mic.
    ///   - sentAttachments: Loads the thumbnails and previews of attachments the user sent.
    ///   - onAction: Called when the user taps a button next to a card, such as "Open Settings".
    ///   - openProviderSettings: Opens Settings → Providers, for a warning that needs something set up.
    public init(
        model: ChatModel, renderers: [any ResultRenderer] = [], autofocus: Bool = false,
        dictation: DictationModel? = nil, sentAttachments: SentAttachmentLoader = SentAttachmentLoader(store: nil),
        onAction: @escaping (ToolAction) -> Void = { _ in }, openProviderSettings: @escaping () -> Void = {}
    ) {
        self.openProviderSettings = openProviderSettings
        self.model = model
        self.dictation = dictation
        self.renderers = renderers
        self.autofocus = autofocus
        self.sent = sentAttachments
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
                activity
            }
            .padding(Spacing.l)
        }
        .accessibilityIdentifier("chat.messages")
        // Dragging the conversation down lowers the keyboard, as in Messages.
        .scrollDismissesKeyboard(.interactively)
        .scrollPosition($position)
        // Open at the latest message. While content grows, follow it only if the user is at the bottom: once they
        // scroll up the view stays where they are. The visible area changing (the keyboard) always keeps the
        // bottom in view, which also covers a third-party keyboard that resizes the area after the first message.
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .alignment)
        .defaultScrollAnchor(isAtBottom ? .bottom : nil, for: .sizeChanges)
        .onScrollGeometryChange(for: Bool.self, of: Self.isAtBottom) { _, atBottom in
            isAtBottom = atBottom
        }
        .overlay {
            if model.items.isEmpty {
                EmptyState(
                    title: String(localized: "chat.empty.title", bundle: .module),
                    message: String(localized: "chat.empty.message", bundle: .module),
                    systemImage: "bubble.left.and.bubble.right")
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Spacing.s) {
                // An empty conversation has nothing to jump to, whatever the scroll geometry says.
                if !isAtBottom, !model.items.isEmpty {
                    JumpToLatestButton(action: jumpToLatest)
                }
                ChatComposer(model: model, autofocus: autofocus, dictation: dictation)
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
            .ibAnimation(.quick, value: isAtBottom)
        }
        .environment(
            \.ibCopyText,
            IBCopyTextAction { [model] text in
                Task { @MainActor in model.copyPlain(text) }
            }
        )
        .quickLookPreview($preview)
        .sheet(item: $selectingText) { SelectTextSheet(text: $0.text) }
        .task(id: model.items.count) { await sent.load(model.items.flatMap(\.sentAttachments)) }
        .onChange(of: model.items.count) { old, new in
            // Sending scrolls the new message into view.
            if new > old, model.items.last?.isUserMessage == true { jumpToLatest() }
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
        // By item, so the sheet keeps its list while it slides away after `shownSources` becomes `nil`.
        .sheet(
            item: Binding(
                get: { model.shownSources.map(SourcesSheet.Shown.init) },
                set: { if $0 == nil { model.dismissSources() } })
        ) { shown in
            SourcesSheet(sources: shown.items, onClose: model.dismissSources)
        }
    }

    /// Whether the end of the conversation is in view above the composer, give or take a little.
    ///
    /// The container is the area between the insets. The top inset is the navigation bar plus, for a conversation
    /// shorter than the screen, the room that keeps it at the bottom, so it counts towards what is in view.
    static func isAtBottom(_ geometry: ScrollGeometry) -> Bool {
        geometry.contentOffset.y + geometry.contentInsets.top + geometry.containerSize.height
            >= geometry.contentSize.height - 24
    }

    /// How the conversation moves to its latest message: a scroll, or a jump with no animation with Reduce Motion.
    static func jumpAnimation(reduceMotion: Bool) -> Animation? {
        Motion.standard.animation(reduceMotion: reduceMotion)
    }

    private func jumpToLatest() {
        withAnimation(Self.jumpAnimation(reduceMotion: reduceMotion)) {
            position.scrollTo(edge: .bottom)
        }
        isAtBottom = true
    }

    /// What IBuddy is doing while the turn runs and no text is arriving: thinking, or running a tool.
    @ViewBuilder
    private var activity: some View {
        switch model.toolActivity {
        case .running(let text)?: ToolStatusLine(text)
        case .confirming?: ToolStatusLine(String(localized: "chat.tool.confirming", bundle: .module))
        case nil: if model.isThinking { ThinkingIndicator() }
        }
    }

    @ViewBuilder
    private func row(for item: ChatItem) -> some View {
        switch item.content {
        case .user(let text, let attachments):
            UserMessage(
                text: text, attachments: sent.items(for: attachments),
                onOpen: { id in preview = sent.url(for: id, in: attachments) },
                onCopy: { model.copyPlain(text) },
                onSelectText: { selectingText = SelectTextSheet.Content(text: text) })
        case .assistant(let text):
            answer(item, text)
        case .attachments(let attachments, let actions):
            AttachmentHost(attachments: attachments, actions: actions, renderers: renderers, onAction: onAction)
        case .truncation(let notice):
            TruncationNote(notice: notice)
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

    private func answer(_ item: ChatItem, _ text: String) -> some View {
        let context = model.answers[item.id]
        // Copy, Share and Sources take the whole turn, so they wait for it to end.
        let actions = context.flatMap { context in
            context.turnEnded
                ? AnswerActionsContent(
                    modelLabel: context.modelLabel, shareText: context.turnText,
                    onCopy: { model.copy(context.turnText) }, sourceCount: context.sources.count,
                    onShowSources: { model.showSources(for: item.id) })
                : nil
        }
        return AnswerLayout(
            isStreaming: item.state == .streaming, showsStreamingMarker: model.toolActivity == nil, actions: actions,
            showsActionRow: (context?.isLastOfTurn ?? false) && (context?.turnEnded ?? false),
            onSelectText: { selectingText = SelectTextSheet.Content(text: ChatModel.plainText(of: text)) },
            content: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    StreamingText(text, isStreaming: item.state == .streaming)
                    if item.state == .stopped {
                        Text("chat.stopped", bundle: .module).font(.caption).foregroundStyle(.secondary)
                    }
                }
            })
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
            dictation: dictation?.composerDictation(), attachments: model.attachments.map(composerAttachments),
            onSend: {
                if let dictation { dictation.send() } else { model.send() }
            }, onStop: model.stop
        )
        .modifier(AttachmentPickers(model: model.attachments))
    }

    private func composerAttachments(_ attachments: ComposerAttachmentsModel) -> ComposerAttachments {
        attachments.composerContent(addMenu: AnyView(AddMenuRows(model: attachments)))
    }
}
