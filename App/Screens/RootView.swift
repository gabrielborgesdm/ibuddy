import IBuddyAgent
import IBuddyDesignSystem
import IBuddyServices
import IBuddyUI
import SwiftUI

/// History, with a conversation pushed on top, plus Settings and confirmations.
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
            HistoryView(model: history) { router.path = [.existing($0.id)] }
                .navigationTitle(Text("history.title"))
                .navigationDestination(for: ConversationRoute.self) { route in
                    ConversationScreen(environment: environment, route: route) {
                        Task { await history.load() }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("history.new", systemImage: "square.and.pencil") { router.startNewConversation() }
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("history.settings", systemImage: "gearshape") { router.showsSettings = true }
                    }
                }
                .task {
                    // The launch work comes first, so history lists what it leaves.
                    await environment.storageReady.value
                    await history.load()
                }
                .onChange(of: router.path) { Task { await history.load() } }
        }
        .sheet(isPresented: $router.showsSettings) { SettingsScreen(environment: environment) }
        .confirmationSheet(environment.sheet)
    }
}
