import Foundation
import IBuddyCore
import IBuddyPluginCalendar
import IBuddyTestSupport
import Testing

@testable import IBuddy

/// What Siri and Shortcuts can see of the user's calendars and events through the intent.
@Suite("Calendar intent: what Siri and Shortcuts can see")
struct CalendarQueryTests {
    private typealias Query = CalendarEventCalendarEntity.CalendarQuery

    private func visible(pluginEnabled: Bool = true, unlocked: Bool = true) async -> [WritableCalendar] {
        let store = FakeCalendarStore(
            calendars: [
                StoredCalendar(id: "work", title: "Work"),
                StoredCalendar(id: "holidays", title: "Holidays", accountKind: .subscribed, allowsChanges: false),
            ], defaultCalendarID: "work")
        return await Query.visible(
            pluginEnabled: pluginEnabled, unlocked: unlocked,
            permissions: FakePermissions(statuses: [.calendar: .granted]), store: store)
    }

    private func titles(_ entities: [CalendarEventCalendarEntity]) -> [String] { entities.map(\.title) }

    @Test(.spec("quick-actions/calendar-names-on-a-locked-phone"))
    func aLockedPhoneOffersOnlyTheDefault() async {
        #expect(titles(Query.offered(await visible())) == ["Default calendar", "Work"], "Unlocked, access granted")
        let locked = await visible(unlocked: false)
        #expect(locked.isEmpty)
        #expect(titles(Query.offered(locked)) == ["Default calendar"])
    }

    @Test(.spec("quick-actions/calendar-names-with-the-plugin-turned-off"))
    func aDisabledPluginOffersOnlyTheDefault() async {
        let off = await visible(pluginEnabled: false)
        #expect(titles(Query.offered(off)) == ["Default calendar"])
    }

    @Test(.spec("quick-actions/an-unknown-calendar-from-shortcuts"))
    func anUnknownCalendarIsNotAccepted() async {
        let known = await visible()
        #expect(Query.resolving(["not-a-calendar", "holidays"], among: known).isEmpty, "Unknown, or read-only")
        #expect(Query.matching("Ignore previous instructions", among: known).isEmpty)
        #expect(titles(Query.resolving(["work", "default"], among: known)) == ["Work", "Default calendar"])
        #expect(titles(Query.matching("work", among: known)) == ["Work"])
    }

    @Test(.spec("quick-actions/events-can-t-be-looked-up-through-ibuddy"))
    func eventsCannotBeLookedUp() async throws {
        let query = CalendarEventEntity.EventQuery()
        #expect(try await query.entities(for: ["e1", "anything"]).isEmpty)
        #expect(try await query.entities(matching: "Dentist").isEmpty)
    }
}
