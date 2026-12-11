import IBuddyAgent
import IBuddyDesignSystem
import IBuddyServices
import IBuddyUI
import SwiftUI

/// History, with a conversation pushed on top, plus the Quick Ask panel, Settings and confirmations.
struct RootView: View {
    let environment: AppEnvironment
    @Bindable private var router: AppRouter
    @State private var history: HistoryModel

    init(environment: AppEnvironment) {
        self.environment = environment
        self.router = environment.router
        _history = State(initialValue: HistoryModel(store: environment.stack.conversations))
    }

    var body: some View {
        NavigationStack(path: $router.path) {
            HistoryView(model: history) { router.path = [$0.id] }
                .navigationTitle(Text("history.title"))
                .navigationDestination(for: UUID.self) { id in
                    ConversationScreen(environment: environment, conversationID: id)
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("history.new", systemImage: "square.and.pencil") { router.showsQuickAsk = true }
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("history.settings", systemImage: "gearshape") { router.showsSettings = true }
                    }
                }
                .task { await history.load() }
                .onChange(of: router.path) { Task { await history.load() } }
        }
        .sheet(
            isPresented: $router.showsQuickAsk, onDismiss: { Task { await history.load() } },
            content: { QuickAskScreen(environment: environment) }
        )
        .sheet(isPresented: $router.showsSettings) { SettingsScreen(environment: environment) }
        .confirmationSheet(environment.sheet)
    }
}
