import IBuddyAgent
import IBuddyPluginSDK
import IBuddyServices
import IBuddyUI
import SwiftUI

/// One saved conversation.
///
/// If a quick action handed it off and it is still running, the screen shows what is saved and refreshes
/// when the turn finishes. If the quick action needed a permission, the app asks for it and answers again.
struct ConversationScreen: View {
    let environment: AppEnvironment
    let conversationID: UUID
    @State private var model: ChatModel?

    var body: some View {
        Group {
            if let model {
                ChatView(model: model, renderers: environment.catalog.renderers(), onAction: perform)
            } else {
                ProgressView()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: conversationID) { await open() }
    }

    private func open() async {
        model = await load()
        if let permission = environment.router.takePendingAccess(for: conversationID) {
            await finish(afterAskingFor: permission)
        } else if await environment.handoff.isRunning(conversationID) {
            await environment.handoff.waitUntilFinished(conversationID)
            model = await load()
        }
    }

    private func load() async -> ChatModel {
        let stored = (try? await environment.stack.conversations.messages(in: conversationID)) ?? []
        return ChatModel(
            conversationID: conversationID, runner: environment.turns, history: ChatItem.items(from: stored))
    }

    /// Asks for the permission the quick action couldn't, and answers the original request if it is allowed.
    private func finish(afterAskingFor permission: SystemPermission) async {
        guard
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
        }
    }
}

/// The Quick Ask panel: a new conversation with the keyboard ready.
struct QuickAskScreen: View {
    let environment: AppEnvironment
    @State private var model: ChatModel?

    var body: some View {
        Group {
            if let model {
                QuickAskView(model: model, renderers: environment.catalog.renderers())
            } else {
                ProgressView()
            }
        }
        .task {
            guard model == nil, let conversation = try? await environment.stack.conversations.createConversation()
            else { return }
            model = ChatModel(conversationID: conversation.id, runner: environment.turns)
        }
    }
}

/// Settings.
struct SettingsScreen: View {
    let environment: AppEnvironment
    @State private var providers: ProvidersSettingsModel
    @State private var plugins: PluginsSettingsModel
    @State private var memory: MemorySettingsModel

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
    }

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // A sheet has no navigation of its own. Without a stack the rows are disabled and there is no title bar.
        NavigationStack {
            SettingsView(providers: providers, plugins: plugins, memory: memory) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("settings.done") { dismiss() } }
            }
        }
    }
}
