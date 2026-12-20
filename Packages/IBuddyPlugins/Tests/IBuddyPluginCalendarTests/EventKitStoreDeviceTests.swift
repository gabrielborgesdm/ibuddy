import EventKit
import Foundation
import Testing

@testable import IBuddyPluginCalendar

/// Runs against the real Calendar database, so it is off unless asked for.
///
/// Set `IBUDDY_DEVICE_TESTS=1` on a device or Mac where the test host already has full access to Calendar. The
/// test makes a calendar of its own and removes it, so no event of the user's is touched.
@Suite("Calendar: EventKit (device)")
struct EventKitStoreDeviceTests {
    private static let enabled =
        ProcessInfo.processInfo.environment["IBUDDY_DEVICE_TESTS"] == "1"
        && EKEventStore.authorizationStatus(for: .event) == .fullAccess

    private func throwawayCalendar(in store: EKEventStore) throws -> EKCalendar {
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "IBuddy test \(UUID().uuidString)"
        guard
            let source = store.defaultCalendarForNewEvents?.source
                ?? store.sources.first(where: { $0.sourceType == .local })
        else { throw CalendarStoreError.noDefaultCalendar }
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        return calendar
    }

    @Test("an event is added, found by its opaque id, moved and deleted", .enabled(if: Self.enabled))
    func addFindMoveDelete() async throws {
        let eventStore = EKEventStore()
        let calendar = try throwawayCalendar(in: eventStore)
        defer { try? eventStore.removeCalendar(calendar, commit: true) }
        let store = EventKitCalendarStore()
        let start = Date(timeIntervalSinceNow: 86_400 * 2).addingTimeInterval(
            -Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60))

        let created = try await store.add(
            PlannedEvent(
                title: "Dentist", start: start, end: start.addingTimeInterval(3_600), allDay: false,
                location: .set("12 Main St"), alertsMinutesBefore: [1440]),
            calendarID: calendar.calendarIdentifier)
        #expect(created.id.count == 16)
        #expect(created.alertsMinutesBefore == [1440])

        let found = try await store.occurrences(id: created.id, near: start)
        #expect(found.map(\.title) == ["Dentist"])

        let moved = try await store.update(
            id: created.id, start: start,
            to: PlannedEvent(
                title: "Dentist", start: start.addingTimeInterval(7_200), end: start.addingTimeInterval(10_800),
                allDay: false, location: .keep, alertsMinutesBefore: []))
        #expect(moved.start == start.addingTimeInterval(7_200))
        #expect(moved.location == "12 Main St", "The location was kept")
        #expect(moved.alertsMinutesBefore.isEmpty)

        try await store.delete(id: created.id, start: moved.start)
        let gone = try await store.occurrences(id: created.id, near: moved.start)
        #expect(gone.isEmpty)
    }

    @Test("one occurrence of a repeating event is deleted and the others stay", .enabled(if: Self.enabled))
    func deleteOneOccurrence() async throws {
        let eventStore = EKEventStore()
        let calendar = try throwawayCalendar(in: eventStore)
        defer { try? eventStore.removeCalendar(calendar, commit: true) }
        let start = Date(timeIntervalSinceNow: 86_400).addingTimeInterval(
            -Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60))
        let series = EKEvent(eventStore: eventStore)
        series.calendar = calendar
        series.title = "Standup"
        series.startDate = start
        series.endDate = start.addingTimeInterval(900)
        series.addRecurrenceRule(
            EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 3)))
        try eventStore.save(series, span: .futureEvents, commit: true)

        let store = EventKitCalendarStore()
        let all = try await store.events(
            from: start.addingTimeInterval(-60), to: start.addingTimeInterval(86_400 * 21),
            calendarID: calendar.calendarIdentifier)
        let occurrences = all.sorted { $0.start < $1.start }
        #expect(occurrences.count == 3)
        let second = try #require(occurrences.dropFirst().first)
        #expect(second.repeats)

        try await store.delete(id: second.id, start: second.start)
        let left = try await store.events(
            from: start.addingTimeInterval(-60), to: start.addingTimeInterval(86_400 * 21),
            calendarID: calendar.calendarIdentifier)
        #expect(left.map(\.start).sorted() == [occurrences[0].start, occurrences[2].start])
    }
}
