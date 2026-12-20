import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

/// What the adapter reports when Calendar only allows adding events: not full access.
private struct AddOnlyAdapter: SystemPermissionAdapter {
    func status(of permission: SystemPermission) async -> PermissionStatus {
        permission == .calendarWriteOnly ? .granted : .denied
    }
    func requestAccess(to _: SystemPermission) async -> PermissionPromptResult { .denied }
}

@Suite("Calendar: permission")
struct PermissionScenarioTests {
    private let store = makeStore(events: [stored("Stand-up", "2026-12-10T13:00:00Z", "2026-12-10T13:30:00Z")])

    @Test(.spec("calendar/calendar-permission-denied"))
    func permissionDenied() async throws {
        let run = try await calendarTurn(
            "what's on my calendar?", calls: [call("list_events")], store: store,
            permissions: FakePermissions(statuses: [.calendar: .denied]))

        let toolRun = try #require(run.runs.first)
        #expect(toolRun.result.isError)
        #expect(toolRun.result.content.contains("permission denied"), "The model can explain it has no access")
        #expect(toolRun.actions == [.openSettings], "…and the user is offered a way to open Settings")
        #expect(toolRun.attachments.isEmpty, "A card-less explanation")
        #expect(run.provider.requests.count == 2, "The model gets to answer")
    }

    @Test(.spec("calendar/calendar-permission-granted-on-first-use"))
    func permissionGrantedOnFirstUse() async throws {
        let permissions = FakePermissions(whenAsked: .grant)
        let run = try await calendarTurn(
            "what's on my calendar?", calls: [call("list_events")], store: store, permissions: permissions)

        let toolRun = try #require(run.runs.first)
        #expect(!toolRun.result.isError, "The original request completes")
        #expect(toolRun.result.content.contains("Stand-up"))
        #expect(await permissions.requests == [.calendar], "Asked once, and the user didn't repeat the request")
        #expect(run.finished)
    }

    @Test(.spec("calendar/denied-access-creates-nothing"))
    func deniedAccessCreatesNothing() async throws {
        let empty = makeStore()
        let run = try await calendarTurn(
            calls: [call("add_event", ["title": .string("Dentist"), "start": .string("2026-12-11T15:00")])],
            store: empty, answers: [.approve(alwaysAllow: false)],
            permissions: FakePermissions(statuses: [.calendar: .denied]))

        #expect(empty.storedEvents.isEmpty, "No event is created")
        #expect(run.results.first?.isError == true)
        #expect(run.runs.first?.actions == [.openSettings])
    }

    @Test(.spec("calendar/add-only-access-counts-as-denied"))
    func addOnlyAccessCountsAsDenied() async throws {
        let broker = SystemPermissionsBroker(adapter: AddOnlyAdapter())
        let run = try await calendarTurn(
            "what's on my calendar?", calls: [call("list_events")], store: store, permissions: broker)

        let toolRun = try #require(run.runs.first)
        #expect(toolRun.result.isError)
        #expect(toolRun.result.content.contains("permission denied"), "The same explanation")
        #expect(toolRun.actions == [.openSettings])
        #expect(toolRun.attachments.isEmpty)
    }
}
