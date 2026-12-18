import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

/// Quick actions that need a system permission.
@Suite("Quick action permissions")
struct QuickActionPermissionTests {
    private typealias Rig = QuickActionTests.Rig

    // MARK: Permissions

    @Test(.spec("quick-actions/permission-granted-from-siri"))
    func permissionGrantedFromSiri() async throws {
        let adapter = ScriptedPermissionAdapter(whenAsked: .granted)
        let rig = try QuickActionTests.rig(
            tools: [
                remindersTool(
                    broker: SystemPermissionsBroker(adapter: adapter, promptWait: .seconds(10), clock: FakeClock()))
            ],
            responses: [.toolCall(name: "list_reminders", arguments: .object([:])), .text("You have two reminders.")])

        let result = await rig.quickAction.ask(
            "what's on my reminders", confirmations: RecordingConfirmationPresenter())

        #expect(adapter.requests == [.reminders], "The system prompt was requested without opening the app")
        #expect(result.message == "You have two reminders.", "Siri answers with the reminders")
        #expect(result.continuation == nil)
    }

    @Test(.spec("quick-actions/permission-prompt-unavailable-from-siri"))
    func permissionPromptUnavailableFromSiri() async throws {
        for behavior in [ScriptedPermissionAdapter.Behavior.cannotShow, .neverAnswered] {
            let clock = FakeClock()
            let adapter = ScriptedPermissionAdapter(whenAsked: behavior)
            let broker = SystemPermissionsBroker(adapter: adapter, promptWait: .seconds(10), clock: clock)
            let rig = try QuickActionTests.rig(
                tools: [remindersTool(broker: broker)],
                responses: [
                    .toolCall(name: "list_reminders", arguments: .object([:])),
                    .text("Please open IBuddy to continue."),
                ])

            let asking = Task {
                await rig.quickAction.ask("what's on my reminders", confirmations: RecordingConfirmationPresenter())
            }
            if behavior == .neverAnswered {
                #expect(await clock.waitForSleepers(1), "The wait for the system prompt is a short one")
                clock.advance(by: .seconds(10))
            }
            let result = await asking.value

            #expect(result.continuation == .needsAccess(.reminders), "It offers “Continue in IBuddy”")
            #expect(result.message.contains("Reminders"), "The response says IBuddy needs access to Reminders")

            let link = try #require(result.continueURL, "Choosing it opens the app on the conversation")
            #expect(
                DeepLink(url: link)
                    == .conversation(result.conversationID, needsAccess: .reminders))
        }
    }

    @Test("a quick action sets how long to wait for the system prompt, and the app doesn't")
    func quickActionSetsThePromptWait() async throws {
        let clock = FakeClock()
        let adapter = ScriptedPermissionAdapter(whenAsked: .neverAnswered)
        // The broker has no wait of its own, like the one the app uses.
        let broker = SystemPermissionsBroker(adapter: adapter, promptWait: nil, clock: clock)
        let rig = try QuickActionTests.rig(
            tools: [remindersTool(broker: broker)],
            responses: [.toolCall(name: "list_reminders", arguments: .object([:])), .text("Open IBuddy.")])

        let asking = Task {
            await rig.quickAction.ask("what's on my reminders", confirmations: RecordingConfirmationPresenter())
        }
        #expect(await clock.waitForSleepers(1), "The quick action waits for the prompt")
        clock.advance(by: .seconds(10))

        #expect(await asking.value.continuation == .needsAccess(.reminders))
    }

    @Test("opening the app from a permission fallback asks for access and answers the original request")
    func appCompletesAPermissionFallback() async throws {
        let rig = try QuickActionTests.rig(
            responses: [.text("Please open IBuddy to continue."), .text("You have two reminders.")])
        let first = await rig.quickAction.ask("what's on my reminders", confirmations: RecordingConfirmationPresenter())
        let permissions = FakePermissions(whenAsked: .grant)
        let continuation = ForegroundContinuation(store: rig.store, permissions: permissions)

        let prompt = try await continuation.prepare(first.conversationID, permission: .reminders)

        #expect(await permissions.requests == [.reminders], "The app asks for access")
        #expect(prompt == "what's on my reminders", "…and the original request is the one to run again")

        let denied = ForegroundContinuation(store: rig.store, permissions: FakePermissions(whenAsked: .deny))
        #expect(
            try await denied.prepare(first.conversationID, permission: .reminders) == nil,
            "Nothing runs again when the user says no")
    }

    // MARK: Helpers

    private func remindersTool(broker: any PermissionsBroker) -> FakeTool {
        FakeTool(name: "list_reminders") { _, _ in
            if let denial = await broker.requireAccess(to: .reminders) { return denial }
            return ToolOutput(forModel: .string("Buy milk, call Ana"))
        }
    }
}
