import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyServices
import IBuddyUI
import SwiftUI

/// One conversation, saved or about to be started.
///
/// A new conversation is created when the screen opens and shown exactly like a saved one, with the keyboard
/// ready. If it is left without a message, it is deleted, so it doesn't clutter history.
///
/// If a quick action handed a saved conversation off and it is still running, the screen shows what is saved
/// and refreshes when the turn finishes. If the quick action needed a permission, the app asks for it and
/// answers again.
struct ConversationScreen: View {
    let environment: AppEnvironment
    let route: ConversationRoute
    /// Called after the screen is left and a new conversation that stayed empty was removed.
    let onLeave: () -> Void
    @State private var conversationID: UUID?
    @State private var model: ChatModel?
    @State private var dictation: DictationModel?
    @State private var picker: ModelPickerModel?
    @State private var sentAttachments: SentAttachmentLoader
    @State private var draftAttachments: ComposerAttachmentsModel?
    /// Lets the words-only footnote offer the search model's download in place.
    @State private var sources: SourcesModel

    init(environment: AppEnvironment, route: ConversationRoute, onLeave: @escaping () -> Void) {
        self.environment = environment
        _sources = State(initialValue: SourcesModel(controller: environment.makeSourcesController()))
        self.route = route
        self.onLeave = onLeave
        _sentAttachments = State(initialValue: SentAttachmentLoader(store: environment.stack.attachments))
    }

    var body: some View {
        Group {
            if let model {
                ChatView(
                    model: model, renderers: PluginRenderer.all(from: environment.catalog.renderersByPlugin()),
                    autofocus: isNew, dictation: dictation,
                    sentAttachments: sentAttachments, onAction: perform,
                    openProviderSettings: { environment.router.showsSettings = true },
                    startNewChat: { environment.router.startNewConversation() },
                    notePreviewer: environment.makeNotePreviewer(),
                    openInApp: { await UIApplication.shared.open($0) }, sources: sources)
            } else {
                ProgressView()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .modelPickerTitle(picker, openProviderSettings: { environment.router.showsSettings = true })
        .task(id: route) { await open() }
        // Settings can change what each model can do, for example the on-device switch, so the title menu reads
        // again when Settings closes.
        .onChange(of: environment.router.showsSettings) { _, shown in
            guard !shown, let picker else { return }
            Task { await picker.refresh() }
        }
        // The camera covers the whole screen and makes it disappear too, so cleaning up waits until the
        // conversation is really left: its route is gone from the navigation path. (Quick Look's preview doesn't.)
        .onDisappear {
            guard !environment.router.path.contains(route) else { return }
            leave()
        }
    }

    private var isNew: Bool {
        if case .new = route { true } else { false }
    }

    private func open() async {
        // The task runs again each time the screen reappears, for example after the camera covered it.
        // The conversation is opened once, so the draft, its attachments and a running answer are kept.
        guard model == nil else { return }
        // A draft can't exist until the launch sweep of attachment files is done.
        await environment.storageReady.value
        switch route {
        case .existing(let id):
            conversationID = id
            adopt(await load(id))
            if let permission = environment.router.takePendingAccess(for: id) {
                await finish(afterAskingFor: permission)
            } else if await environment.handoff.isRunning(id) {
                await environment.handoff.waitUntilFinished(id)
                adopt(await load(id))
            }
        case .new:
            guard let conversation = try? await environment.stack.conversations.createConversation()
            else { return }
            conversationID = conversation.id
            adopt(makeChat(conversationID: conversation.id, history: [], staysOnDevice: false))
        }
    }

    /// Shows `chat`, with dictation into its draft.
    private func adopt(_ chat: ChatModel) {
        model = chat
        // The old chat's dictation stops before the new one takes the microphone.
        if let old = dictation { Task { await old.stop() } }
        dictation = DictationModel(
            chat: chat, service: environment.dictation, permissions: environment.dictationPermissions,
            memory: environment.preferences, announcer: SystemDictationAnnouncer(),
            keyboardLanguage: SystemDictationSupport.keyboardLanguage, openSettings: SystemDictationSupport.openSettings
        )
    }

    private func load(_ id: UUID) async -> ChatModel {
        let stored = (try? await environment.stack.conversations.messages(in: id)) ?? []
        let staysOnDevice = (try? await environment.stack.conversations.conversation(id))?.staysOnDevice ?? false
        return makeChat(conversationID: id, history: ChatItem.items(from: stored), staysOnDevice: staysOnDevice)
    }

    /// A conversation's models: the chat, and the model picker and attachments that belong to it.
    private func makeChat(conversationID: UUID, history: [ChatItem], staysOnDevice: Bool) -> ChatModel {
        let picker = ModelPickerModel(
            conversationID: conversationID, routing: environment.routing, store: environment.stack.conversations,
            account: environment.chatGPT)
        var attachments: ComposerAttachmentsModel?
        if let files = environment.stack.attachments {
            let model = ComposerAttachmentsModel(
                conversationID: conversationID, store: files, preparer: environment.attachmentPreparer, picker: picker,
                camera: environment.cameraPermissions)
            model.openSettings = {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            attachments = model
        }
        self.picker = picker
        draftAttachments = attachments
        return ChatModel(
            conversationID: conversationID, runner: environment.turns, history: history, staysOnDevice: staysOnDevice,
            chatGPT: environment.chatGPTSettings, attachments: attachments)
    }

    /// Removes a new conversation that was never used, then lets history read again.
    private func leave() {
        // Attachments that were never sent are deleted, whether or not the conversation is kept.
        draftAttachments?.discardAll()
        guard isNew, let conversationID, model?.items.isEmpty == true else {
            onLeave()
            return
        }
        let store = environment.stack.conversations
        Task {
            try? await store.deleteIfEmpty(conversationID)
            onLeave()
        }
    }

    /// Asks for the permission the quick action couldn't, and answers the original request if it is allowed.
    private func finish(afterAskingFor permission: SystemPermission) async {
        guard
            let conversationID,
            let prompt = try? await environment.continuation.prepare(conversationID, permission: permission),
            let model
        else { return }
        model.draft = prompt
        model.send()
    }

    private func perform(_ action: ToolAction) {
        switch action {
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case .openURL(_, let url):
            UIApplication.shared.open(url)
        case .openSources:
            environment.router.showsSettings = true
        }
    }
}

/// Settings.
struct SettingsScreen: View {
    let environment: AppEnvironment
    @State private var providers: ProvidersSettingsModel
    @State private var plugins: PluginsSettingsModel
    @State private var memory: MemorySettingsModel
    @State private var sources: SourcesModel

    init(environment: AppEnvironment) {
        self.environment = environment
        let orchestrator = environment.orchestrator
        _providers = State(
            initialValue: ProvidersSettingsModel(
                statuses: { await orchestrator.providerStatuses() }, preferences: environment.preferences))
        _plugins = State(
            initialValue: PluginsSettingsModel(
                catalog: environment.catalog, preferences: environment.preferences,
                permissions: environment.permissions))
        _memory = State(
            initialValue: MemorySettingsModel(memory: environment.memory, preferences: environment.preferences))
        _sources = State(initialValue: SourcesModel(controller: environment.makeSourcesController()))
    }

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // A sheet has no navigation of its own. Without a stack the rows are disabled and there is no title bar.
        NavigationStack {
            SettingsView(
                providers: providers, chatGPT: environment.chatGPTSettings, plugins: plugins, memory: memory,
                sources: sources
            ) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("settings.done") { dismiss() } }
            }
        }
    }
}
