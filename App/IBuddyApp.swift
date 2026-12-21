import AppIntents
import IBuddyAgent
import IBuddyDesignSystem
import SwiftUI
import UserNotifications
import os

/// The app entry point.
@main
struct IBuddyApp: App {
    @State private var environment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let environment = Self.makeEnvironment()
        AppDependencyManager.shared.add(dependency: environment)
        environment.registerBackgroundWork()
        environment.startKnowledge()
        UNUserNotificationCenter.current().delegate = environment.notifications
        _environment = State(initialValue: environment)
    }

    var body: some Scene {
        WindowGroup {
            RootView(environment: environment)
                .onOpenURL { environment.router.open(url: $0) }
                .task { openLaunchLink() }
                .task { await environment.prepareChatGPT() }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active: Task { await environment.knowledgeBecameActive() }
                    case .background: environment.knowledgeEnteredBackground()
                    default: break
                    }
                }
        }
    }

    /// Builds the services.
    ///
    /// If the saved data can't be opened the app still starts, with nothing saved.
    private static func makeEnvironment() -> AppEnvironment {
        let configuration = AppEnvironment.Configuration.current()
        do {
            return try AppEnvironment(configuration)
        } catch {
            Logger(subsystem: "dev.ibuddy", category: "app").error("Could not open the saved data: \(error)")
            var fallback = configuration
            fallback.inMemory = true
            // An in-memory store can't fail to open.
            if let environment = try? AppEnvironment(fallback) { return environment }
            preconditionFailure("The in-memory store could not be created.")
        }
    }

    /// Debug builds can open a link at launch, which is how the UI tests reach Quick Ask.
    private func openLaunchLink() {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "--open-url"), arguments.indices.contains(index + 1),
                let url = URL(string: arguments[index + 1])
            else { return }
            environment.router.open(url: url)
        #endif
    }
}
