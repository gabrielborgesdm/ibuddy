import Foundation
import IBuddyAgent
import IBuddyUI
import Testing

@testable import IBuddy

/// The app's wiring, built the way a launch builds it.
@Suite("App")
struct AppSmokeTests {
    @MainActor
    private func environment() throws -> AppEnvironment {
        var configuration = AppEnvironment.Configuration()
        configuration.inMemory = true
        configuration.usesMockProvider = true
        return try AppEnvironment(configuration)
    }

    @Test("an in-memory launch loads the Reminders plugin without problems")
    @MainActor
    func loadsThePlugins() throws {
        let environment = try environment()
        #expect(environment.catalog.problems.isEmpty)
        #expect(environment.catalog.entries.map(\.manifest.id).contains("ibuddy.reminders"))
    }

    @Test("a question put to the wired app is answered and saved")
    @MainActor
    func answersAQuestion() async throws {
        let environment = try environment()
        let result = await environment.quickAction.ask("hello", confirmations: environment.confirmations)
        #expect(!result.message.isEmpty)
        let saved = try await environment.stack.conversations.messages(in: result.conversationID)
        #expect(saved.first?.content == "hello")
    }

    @Test("two in-memory launches don't share preferences")
    @MainActor
    func launchesAreIsolated() throws {
        let first = try environment()
        let second = try environment()
        first.preferences.setPluginEnabled(false, pluginID: "ibuddy.reminders")
        #expect(first.preferences.isPluginEnabled("ibuddy.reminders") == false)
        #expect(second.preferences.isPluginEnabled("ibuddy.reminders") == true)
    }
}
