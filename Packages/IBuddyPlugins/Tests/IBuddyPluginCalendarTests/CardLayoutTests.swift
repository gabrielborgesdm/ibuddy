import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

@Suite("Calendar: card layout")
struct CardLayoutTests {
    private func payload(
        for events: [StoredEvent], from: String, to: String, zone: TimeZone = utc
    ) async throws -> JSONValue {
        let store = makeStore(events: events)
        let list = try await tool("list_events", store: store)
        let output = try await list.run(args(["from": .string(from), "to": .string(to)]), toolContext(zone: zone))
        return try #require(output.attachments.first).payload
    }

    @Test("one day: all-day first, then by start, with times and no day headers")
    func oneDay() async throws {
        let events = [
            stored("Meeting", "2026-12-10T15:00:00Z", "2026-12-10T16:00:00Z"),
            stored("Call", "2026-12-10T09:00:00Z", "2026-12-10T09:30:00Z"),
            stored("Birthday", "2026-12-10T00:00:00Z", "2026-12-11T00:00:00Z", allDay: true),
        ]
        let layout = EventCard.layout(
            of: try await payload(for: events, from: "2026-12-10", to: "2026-12-10"), locale: enUS, timeZone: utc)
        let rows = layout.sections.flatMap(\.rows)
        #expect(rows.map(\.title) == ["Birthday", "Call", "Meeting"])
        #expect(rows.map(\.time) == ["All day", "9:00 – 9:30 AM", "3:00 – 4:00 PM"])
        #expect(layout.sections.first?.header == nil)
    }

    @Test("a week is grouped by day, and an event from before the range reads 'Until'")
    func week() async throws {
        let events = [
            stored("Dentist", "2026-12-14T15:00:00Z", "2026-12-14T16:00:00Z"),
            stored("Lunch", "2026-12-16T12:00:00Z", "2026-12-16T13:00:00Z"),
            stored("Trip", "2026-12-12T00:00:00Z", "2026-12-16T00:00:00Z", allDay: true),
        ]
        let layout = EventCard.layout(
            of: try await payload(for: events, from: "2026-12-14", to: "2026-12-18"), locale: enUS, timeZone: utc)
        #expect(layout.sections.map(\.header) == ["Mon, Dec 14", "Wed, Dec 16"])
        let monday = try #require(layout.sections.first)
        #expect(monday.rows.map(\.title) == ["Trip", "Dentist"])
        #expect(monday.rows.first?.time == "Until Tue", "The trip began before the range")
        #expect(
            monday.rows.last?.spokenLabel.contains("3:00 to 4:00 PM") == true, "\(monday.rows.last?.spokenLabel ?? "")")
        #expect(monday.rows.last?.url == EventCard.calendarURL(on: date("2026-12-14T15:00:00Z")))
    }

    @Test("times follow the device's zone and clock")
    func zoneAndClock() async throws {
        let events = [stored("Dentist", "2026-12-10T15:00:00Z", "2026-12-10T16:00:00Z")]
        let sao = TimeZone(identifier: "America/Sao_Paulo") ?? utc
        let payload = try await payload(for: events, from: "2026-12-10", to: "2026-12-10", zone: sao)
        let british = EventCard.layout(of: payload, locale: Locale(identifier: "en_GB"), timeZone: sao)
        #expect(british.sections.first?.rows.first?.time.contains("12:00") == true, "\(british)")
    }

    @Test("the card is capped at fifty events and says how many were left out")
    func leftOut() async throws {
        let many = (0..<62).map {
            stored(
                "E\($0)", "2026-12-10T\(String(format: "%02d", 12 + $0 / 60)):\(String(format: "%02d", $0 % 60)):00Z",
                "2026-12-10T23:59:00Z", id: "e\($0)")
        }
        let store = makeStore(events: many)
        let list = try await tool("list_events", store: store)
        let output = try await list.run(
            args(["from": .string("2026-12-10"), "to": .string("2026-12-10")]), toolContext())
        let layout = EventCard.layout(of: try #require(output.attachments.first).payload, locale: enUS, timeZone: utc)
        #expect(layout.rowCount == 50)
        #expect(layout.leftOut == 12)
        #expect(layout.moreURL != nil)
        #expect(output.forModel["left_out"]?.numberValue == 12)
    }

    @Test("an added event shows its alert, and addedEvent reads it back")
    func added() async throws {
        let store = makeStore()
        let add = try await tool("add_event", store: store)
        let output = try await add.run(
            args([
                "title": .string("Dentist"), "start": .string("2026-12-11T15:00"),
                "alerts_minutes_before": .array([.number(1440)]),
            ]), toolContext())
        let card = try #require(output.attachments.first)
        #expect(card.title == "Added to Calendar")
        let layout = EventCard.layout(of: card.payload, locale: enUS, timeZone: utc)
        #expect(layout.sections.first?.rows.first?.alerts == "1 day before")
        let event = try #require(CalendarPlugin.addedEvent(in: card))
        #expect(
            event.title == "Dentist" && event.start == date("2026-12-11T15:00:00Z")
                && event.alertsMinutesBefore == [1440])
        let list = try await tool("list_events", store: store)
        let listing = try await list.run(
            args(["from": .string("2026-12-11"), "to": .string("2026-12-11")]), toolContext())
        #expect(CalendarPlugin.addedEvent(in: try #require(listing.attachments.first)) == nil)
    }

    @Test("an added event carries its calendar's identifier, or \"default\" when the default calendar was used")
    func addedCalendarIdentifier() async throws {
        let add = try await tool("add_event", store: makeStore())
        let plain = try await add.run(
            args(["title": .string("Dentist"), "start": .string("2026-12-11T15:00")]), toolContext())
        let defaultCard = try #require(plain.attachments.first)
        let inDefault = try #require(CalendarPlugin.addedEvent(in: defaultCard))
        #expect(inDefault.calendarID == CalendarPlugin.defaultCalendarID)

        let named = try await add.run(
            args(["title": .string("Dentist"), "start": .string("2026-12-11T15:00"), "calendar": .string("Work")]),
            toolContext())
        let workCard = try #require(named.attachments.first)
        let inWork = try #require(CalendarPlugin.addedEvent(in: workCard))
        #expect(inWork.calendarID == "work" && inWork.calendar == "Work")
    }

    @Test("\"the default calendar\" is the bare default word, and a real name is not")
    func theDefaultCalendar() {
        for word in ["default", "Default calendar", "  The Default Calendar "] {
            #expect(CalendarMapping.isDefaultWord(word), "\(word)")
        }
        #expect(!CalendarMapping.isDefaultWord("Home") && !CalendarMapping.isDefaultWord("the calendar"))
    }
}
