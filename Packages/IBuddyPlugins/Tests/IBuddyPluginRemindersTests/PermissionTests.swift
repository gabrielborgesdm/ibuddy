import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginReminders

/// A broker whose prompt can't be shown from where the turn runs.
private struct NeedsTheAppBroker: PermissionsBroker {
    func status(of _: SystemPermission) async -> PermissionStatus { .notDetermined }
    func request(_: SystemPermission) async -> PermissionResult { .needsForeground }
}

@Suite("Reminders: permission")
struct PermissionTests {
    private let store = FakeReminderStore(reminders: [reminder("Call mum", due: "2026-12-10T18:00:00Z")])

    /// A whole turn in which the model lists the reminders.
    private func listTurn(
        permissions: any PermissionsBroker
    ) async throws -> (runs: [ToolRun], provider: MockProvider) {
        let provider = MockProvider(responses: [
            .toolCall(name: "list_reminders", arguments: .object([:])), .text("Done."),
        ])
        let store = self.store
        let catalog = PluginCatalog(
            registrations: [RemindersPlugin.registration(store: store)],
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id, permissions: permissions) })
        let orchestrator = Orchestrator(
            catalog: catalog, provider: provider, confirmations: RecordingConfirmationPresenter(),
            router: OfferEverythingRouter())
        var runs: [ToolRun] = []
        for try await event in await orchestrator.run(
            TurnRequest(messages: [.user("what's on my reminders?")], context: toolContext()))
        {
            if case .toolFinished(let run) = event { runs.append(run) }
        }
        return (runs, provider)
    }

    @Test(.spec("reminders/reminders-permission-denied"))
    func permissionDenied() async throws {
        let permissions = FakePermissions(statuses: [.reminders: .denied])

        let (runs, provider) = try await listTurn(permissions: permissions)

        let run = try #require(runs.first)
        #expect(run.result.isError)
        #expect(run.result.content.contains("permission denied"), "The model can explain that it has no access")
        #expect(run.actions == [.openSettings], "…and the user is offered a way to open Settings")
        #expect(run.attachments.isEmpty)
        #expect(provider.requests.count == 2, "The model gets the chance to answer")
    }

    @Test(.spec("reminders/reminders-permission-granted-on-first-use"))
    func permissionGrantedOnFirstUse() async throws {
        let permissions = FakePermissions(whenAsked: .grant)

        let (runs, _) = try await listTurn(permissions: permissions)

        let run = try #require(runs.first)
        #expect(!run.result.isError, "The original request completes")
        #expect(run.result.content.contains("Call mum"))
        #expect(await permissions.requests == [.reminders], "Asked once, and the user didn't repeat the request")
    }

    @Test("when the prompt can only be shown in the app, the result says so")
    func needsTheApp() async throws {
        let tool = try await tool("list_reminders", store: store, permissions: NeedsTheAppBroker())

        let output = try await tool.run(.object([:]), toolContext())

        #expect(output.isError)
        #expect(output.needsForegroundPermission == .reminders)
    }

    @Test("a denied permission stops the add tool before anything is created")
    func addNeedsPermission() async throws {
        let permissions = FakePermissions(statuses: [.reminders: .denied])
        let tool = try await tool("add_reminder", store: store, permissions: permissions)

        let output = try await tool.run(.object(["title": .string("Buy milk")]), toolContext())

        #expect(output.isError)
        #expect(store.added.isEmpty)
    }
}
