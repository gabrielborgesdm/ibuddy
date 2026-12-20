import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

/// What the calendar card says, from its pure layout, with fixed time, locale and time zone.
@Suite("Calendar: the card")
struct CardScenarioTests {
    private func card(
        _ events: [StoredEvent], from: String, to: String, zone: TimeZone = utc, locale: Locale = enUS
    ) async throws -> (attachment: IBuddyPluginSDK.Attachment, layout: EventCard.Layout) {
        let list = try await tool("list_events", store: makeStore(events: events))
        let output = try await list.run(
            args(["from": .string(from), "to": .string(to)]), toolContext(zone: zone, locale: locale))
        let attachment = try #require(output.attachments.first)
        return (attachment, EventCard.layout(of: attachment.payload, locale: locale, timeZone: zone))
    }

    /// The seconds since Calendar's own reference date, worked out from the Unix time rather than the code's way.
    private func calshow(_ iso: String) -> URL? {
        URL(string: "calshow:\(Int(date(iso).timeIntervalSince1970 - 978_307_200))")
    }

    private func numberedEvents(_ count: Int, spreadOverDays: Bool) -> [StoredEvent] {
        (0..<count).map { index in
            let day = spreadOverDays ? index : 0
            let start = date("2026-12-10T08:00:00Z").addingTimeInterval(
                Double(day * 86_400 + (spreadOverDays ? 0 : index * 60)))
            return StoredEvent(
                identifier: "n\(index)", title: "Event \(index)", location: nil, start: start,
                end: start.addingTimeInterval(30), allDay: false, calendarID: "home", repeats: false, attendees: [],
                organizerIsCurrentUser: nil, alertsMinutesBefore: [])
        }
    }

    @Test(.spec("calendar/one-day-s-events"))
    func oneDaysEvents() async throws {
        let result = try await card(
            [
                stored("Meeting", "2026-12-10T15:00:00Z", "2026-12-10T16:00:00Z"),
                stored("Call", "2026-12-10T09:00:00Z", "2026-12-10T09:30:00Z"),
                stored("Birthday", "2026-12-10T00:00:00Z", "2026-12-11T00:00:00Z", allDay: true),
            ], from: "2026-12-10", to: "2026-12-10")

        #expect(result.attachment.title == "Today")
        let rows = result.layout.sections.flatMap(\.rows)
        #expect(rows.map(\.title) == ["Birthday", "Call", "Meeting"])
        #expect(rows.map(\.time) == ["All day", "9:00 – 9:30 AM", "3:00 – 4:00 PM"])
        #expect(result.layout.sections.map(\.header) == [nil], "One day has no day headings")
    }

    @Test(.spec("calendar/a-week-grouped-by-day"))
    func aWeekGroupedByDay() async throws {
        let result = try await card(
            [
                stored("Dentist", "2026-12-14T15:00:00Z", "2026-12-14T16:00:00Z"),
                stored("Lunch", "2026-12-16T12:00:00Z", "2026-12-16T13:00:00Z"),
            ], from: "2026-12-14", to: "2026-12-20")

        #expect(result.layout.sections.map(\.header) == ["Mon, Dec 14", "Wed, Dec 16"], "No heading for Tuesday")
        #expect(result.layout.sections.map { $0.rows.map(\.title) } == [["Dentist"], ["Lunch"]])
    }

    @Test(.spec("calendar/an-event-that-started-earlier"))
    func anEventThatStartedEarlier() async throws {
        let result = try await card(
            [stored("Trip", "2026-12-09T00:00:00Z", "2026-12-13T00:00:00Z", allDay: true)],
            from: "2026-12-10", to: "2026-12-10")

        let rows = result.layout.sections.flatMap(\.rows)
        #expect(rows.count == 1, "One row, not one per day")
        #expect(rows.first?.time == "Until Sat")
    }

    @Test(.spec("calendar/times-follow-the-device"))
    func timesFollowTheDevice() async throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let british = Locale(identifier: "en_GB")
        let events = [
            stored("Before", "2026-03-07T12:00:00Z", "2026-03-07T13:00:00Z"),
            stored("After", "2026-03-08T12:00:00Z", "2026-03-08T13:00:00Z"),
        ]

        let winter = try await card(events, from: "2026-03-07", to: "2026-03-07", zone: newYork, locale: british)
        let summer = try await card(events, from: "2026-03-08", to: "2026-03-08", zone: newYork, locale: british)

        let times = [winter, summer].compactMap { $0.layout.sections.first?.rows.first?.time }
        #expect(
            times == ["07:00 – 08:00", "08:00 – 09:00"],
            "24-hour, in New York, an hour apart across the clock change: \(times)")
    }

    @Test(.spec("calendar/tapping-an-event-opens-calendar-on-its-day"))
    func tappingAnEventOpensCalendarOnItsDay() async throws {
        let result = try await card(
            [
                stored("Dentist", "2026-12-14T15:00:00Z", "2026-12-14T16:00:00Z"),
                stored("Lunch", "2026-12-16T12:00:00Z", "2026-12-16T13:00:00Z"),
            ], from: "2026-12-14", to: "2026-12-20")

        let urls = result.layout.sections.flatMap(\.rows).map(\.url)
        #expect(urls == [calshow("2026-12-14T15:00:00Z"), calshow("2026-12-16T12:00:00Z")])
    }

    @Test(.spec("calendar/an-event-with-voiceover"))
    func anEventWithVoiceOver() async throws {
        let events = [
            stored(
                "Standup", "2026-12-14T09:00:00Z", "2026-12-14T09:30:00Z", calendar: "work", repeats: true,
                location: "Room 4"),
            stored("Dentist", "2026-12-15T15:00:00Z", "2026-12-15T16:00:00Z"),
        ]

        let week = try await card(events, from: "2026-12-14", to: "2026-12-20")
        let day = try await card(events, from: "2026-12-14", to: "2026-12-14")

        let standup = try #require(week.layout.sections.first?.rows.first)
        #expect(
            standup.spokenLabel == "Standup, Mon, Dec 14, 9:00 to 9:30 AM, Work, Room 4, repeats",
            "\(standup.spokenLabel)")
        #expect(standup.hint == "Opens Calendar on this day.", "It says the event opens Calendar")
        let oneDay = try #require(day.layout.sections.first?.rows.first)
        #expect(oneDay.spokenLabel == "Standup, 9:00 to 9:30 AM, Work, Room 4, repeats", "\(oneDay.spokenLabel)")
        let plain = try #require(week.layout.sections.last?.rows.first)
        #expect(plain.spokenLabel == "Dentist, Tue, Dec 15, 3:00 to 4:00 PM, Home", "Nothing is said that isn't there")
    }

    @Test(.spec("calendar/an-event-with-voice-control"))
    func anEventWithVoiceControl() async throws {
        let result = try await card(
            [
                stored("Dentist", "2026-12-14T15:00:00Z", "2026-12-14T16:00:00Z"),
                stored("Lunch with Ana", "2026-12-16T12:00:00Z", "2026-12-16T13:00:00Z"),
            ], from: "2026-12-14", to: "2026-12-20")

        let rows = result.layout.sections.flatMap(\.rows)
        #expect(rows.map(\.inputLabels) == [["Dentist"], ["Lunch with Ana"]], "'Tap Dentist' reaches the row")
        #expect(rows.allSatisfy { $0.url != nil }, "and tapping it opens Calendar")
    }

    @Test(.spec("calendar/more-than-ten-events"))
    func moreThanTenEvents() async throws {
        let result = try await card(numberedEvents(23, spreadOverDays: false), from: "2026-12-10", to: "2026-12-10")

        let collapsed = EventCard.visibleSections(of: result.layout, showingAll: false)
        #expect(collapsed.flatMap(\.rows).map(\.title) == (0..<10).map { "Event \($0)" }, "The first ten")
        #expect(EventCard.showAllTitle(result.layout.rowCount) == "Show all 23")
        let expanded = EventCard.visibleSections(of: result.layout, showingAll: true)
        #expect(expanded.flatMap(\.rows).count == 23, "Show all shows the rest")
    }

    @Test(.spec("calendar/more-than-ten-events"))
    func tenEventsOrFewerAreNotShortened() async throws {
        let result = try await card(numberedEvents(10, spreadOverDays: false), from: "2026-12-10", to: "2026-12-10")

        #expect(EventCard.visibleSections(of: result.layout, showingAll: false).flatMap(\.rows).count == 10)
        #expect(result.layout.rowCount <= EventCard.firstRows, "so there's nothing for 'Show all' to show")
    }

    @Test(.spec("calendar/events-left-out-of-the-result"))
    func eventsLeftOutOfTheResult() async throws {
        let events = numberedEvents(62, spreadOverDays: true)
        let result = try await card(events, from: "2026-12-10", to: "2027-02-20")

        #expect(result.layout.rowCount == 50, "The listing returned fifty")
        #expect(result.layout.leftOut == 12)
        #expect(EventCard.moreTitle(result.layout.leftOut) == "12 more in Calendar")
        #expect(
            result.layout.moreURL == calshow("2027-01-29T08:00:00Z"),
            "It opens Calendar on the day of the fifty-first event, the first not shown")
    }

    @Test(.spec("calendar/an-added-event-shows-its-alert"))
    func anAddedEventShowsItsAlert() async throws {
        let add = try await tool("add_event", store: makeStore())
        let output = try await add.run(
            args([
                "title": .string("Dentist"), "start": .string("2026-12-11T15:00"),
                "alerts_minutes_before": .array([.number(1440)]),
            ]), toolContext())

        let card = try #require(output.attachments.first)
        #expect(card.title == "Added to Calendar")
        let row = try #require(
            EventCard.layout(of: card.payload, locale: enUS, timeZone: utc).sections.first?.rows.first)
        #expect(row.title == "Dentist" && row.alerts == "1 day before")
        #expect(row.spokenLabel.hasSuffix("1 day before"), "VoiceOver reads the alert too")
    }
}
