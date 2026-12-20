import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

/// A store that counts how many times events were read, so a test can say that none were.
final class CountingStore: CalendarStore {
    private let base: FakeCalendarStore
    private let reads = LockedCounter()

    init(_ base: FakeCalendarStore) { self.base = base }

    var eventReads: Int { reads.value }
    func calendars() async throws -> [CalendarInfo] { try await base.calendars() }
    func defaultCalendar() async throws -> CalendarInfo? { try await base.defaultCalendar() }
    func events(from start: Date, to end: Date, calendarID: String?) async throws -> [EventItem] {
        reads.increment()
        return try await base.events(from: start, to: end, calendarID: calendarID)
    }
    func occurrences(id: String, near start: Date) async throws -> [EventItem] {
        try await base.occurrences(id: id, near: start)
    }
    func add(_ event: PlannedEvent, calendarID: String?) async throws -> EventItem {
        try await base.add(event, calendarID: calendarID)
    }
    func update(id: String, start: Date, to event: PlannedEvent) async throws -> EventItem {
        try await base.update(id: id, start: start, to: event)
    }
    func delete(id: String, start: Date) async throws { try await base.delete(id: id, start: start) }
}

final class LockedCounter: @unchecked Sendable {  // SAFETY: every access to `count` takes `lock`.
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

/// What `list_events` returns for the listing scenarios of the spec.
@Suite("Calendar: listing events")
struct ListingScenarioTests {
    private func list(
        _ arguments: JSONValue, store: any CalendarStore = makeStore()
    ) async throws -> ToolOutput {
        try await tool("list_events", store: store).run(arguments, toolContext())
    }

    private func titles(_ output: ToolOutput) -> [String] {
        output.forModel["events"]?.arrayValue?.compactMap { $0["title"]?.stringValue } ?? []
    }

    private func cardTitles(_ output: ToolOutput) -> [String] {
        output.attachments.first?.payload["events"]?.arrayValue?.compactMap { $0["title"]?.stringValue } ?? []
    }

    @Test(.spec("calendar/list-today-s-events"))
    func listTodaySEvents() async throws {
        let store = makeStore(events: [
            stored("Review", "2026-12-10T18:00:00Z", "2026-12-10T19:00:00Z"),
            stored("Lunch", "2026-12-10T13:00:00Z", "2026-12-10T14:00:00Z"),
            stored("Call", "2026-12-10T15:00:00Z", "2026-12-10T15:30:00Z"),
            stored("Tomorrow", "2026-12-11T09:00:00Z", "2026-12-11T10:00:00Z"),
        ])
        let output = try await list(.object([:]), store: store)

        #expect(titles(output) == ["Lunch", "Call", "Review"], "The three events today, in time order")
        #expect(cardTitles(output) == ["Lunch", "Call", "Review"], "The card lists them in the same order")
        #expect(output.attachments.first?.kind == "calendar.card")
    }

    @Test(.spec("calendar/list-a-range"))
    func listARange() async throws {
        let store = makeStore(events: [
            stored("Before", "2026-12-13T09:00:00Z", "2026-12-13T10:00:00Z"),
            stored("Monday", "2026-12-14T09:00:00Z", "2026-12-14T10:00:00Z"),
            stored("Sunday", "2026-12-20T09:00:00Z", "2026-12-20T10:00:00Z"),
            stored("After", "2026-12-21T09:00:00Z", "2026-12-21T10:00:00Z"),
        ])
        let output = try await list(args(["from": .string("2026-12-14"), "to": .string("2026-12-20")]), store: store)

        #expect(titles(output) == ["Monday", "Sunday"], "Only events that overlap the week")
    }

    @Test(.spec("calendar/an-event-that-began-yesterday-and-is-still-going"))
    func anEventThatBeganYesterday() async throws {
        let store = makeStore(events: [
            stored("Trip", "2026-12-09T10:00:00Z", "2026-12-12T10:00:00Z"),
            stored("Over", "2026-12-08T10:00:00Z", "2026-12-09T10:00:00Z"),
        ])
        let output = try await list(.object([:]), store: store)

        #expect(titles(output) == ["Trip"], "The trip is listed, and one that ended yesterday is not")
    }

    @Test(.spec("calendar/filter-by-calendar"))
    func filterByCalendar() async throws {
        let store = makeStore(events: [
            stored("Standup", "2026-12-10T13:00:00Z", "2026-12-10T13:30:00Z", calendar: "work"),
            stored("Dinner", "2026-12-10T19:00:00Z", "2026-12-10T20:00:00Z", calendar: "home"),
        ])
        let output = try await list(args(["calendar": .string("Work")]), store: store)

        #expect(titles(output) == ["Standup"])
    }

    @Test(.spec("calendar/unknown-calendar-name"))
    func unknownCalendarName() async throws {
        let store = CountingStore(makeStore())
        let output = try await list(args(["calendar": .string("Gym")]), store: store)

        #expect(output.isError)
        let text = jsonText(output.forModel)
        #expect(text.contains("no calendar named 'Gym'"), "It says the calendar wasn't found: \(text)")
        #expect(text.contains("Home") && text.contains("Work"), "…and names the calendars there are")
        #expect(output.trust == .untrusted, "Calendar names are stored text")
        #expect(store.eventReads == 0)
    }

    @Test(.spec("calendar/two-calendars-with-the-same-name"))
    func twoCalendarsWithTheSameName() async throws {
        let base = FakeCalendarStore(
            calendars: [
                StoredCalendar(id: "a", title: "Work", accountKind: .iCloud),
                StoredCalendar(id: "b", title: "Work", accountKind: .google),
            ], events: [stored("Standup", "2026-12-10T13:00:00Z", "2026-12-10T13:30:00Z", calendar: "a")])
        let store = CountingStore(base)
        let output = try await list(args(["calendar": .string("Work")]), store: store)

        #expect(output.isError)
        let text = jsonText(output.forModel)
        #expect(text.contains("Work (iCloud)") && text.contains("Work (Google)"), "Both are named: \(text)")
        #expect(text.contains("Ask the user which one"))
        #expect(store.eventReads == 0, "No events are read")
    }

    @Test(.spec("calendar/no-events"))
    func noEvents() async throws {
        let output = try await list(.object([:]))

        #expect(!output.isError)
        #expect(output.forModel["count"]?.numberValue == 0)
        #expect(output.forModel["note"]?.stringValue == "There are no events in that range.")
        #expect(output.attachments.isEmpty, "No card")
    }

    @Test(.spec("calendar/range-too-long"))
    func rangeTooLong() async throws {
        let store = CountingStore(makeStore())
        let output = try await list(args(["from": .string("2026-12-01"), "to": .string("2027-03-15")]), store: store)

        #expect(output.isError)
        #expect(jsonText(output.forModel).contains("shorter range"), "It tells the model to ask for less")
        #expect(store.eventReads == 0)

        let longestAllowed = try await list(
            args(["from": .string("2026-12-01"), "to": .string("2027-03-03")]), store: store)
        #expect(!longestAllowed.isError, "93 days are allowed")
    }

    @Test(.spec("calendar/range-that-ends-before-it-starts"))
    func rangeThatEndsBeforeItStarts() async throws {
        let store = CountingStore(makeStore())
        for (from, to) in [("2026-12-14T10:00", "2026-12-14T09:00"), ("2026-12-14T10:00", "2026-12-14T10:00")] {
            let output = try await list(args(["from": .string(from), "to": .string(to)]), store: store)
            #expect(output.isError, "\(from) to \(to)")
        }
        #expect(store.eventReads == 0)
    }

    @Test(.spec("calendar/many-events"))
    func manyEvents() async throws {
        // 62 events, five minutes long, every ten minutes from 13:00 on the 10th.
        let formatter = ISO8601DateFormatter()
        let first = date("2026-12-10T13:00:00Z")
        let events = (0..<62).map { index in
            let start = first.addingTimeInterval(Double(index) * 600)
            return stored(
                "Event \(index)", formatter.string(from: start), formatter.string(from: start.addingTimeInterval(300)))
        }
        let output = try await list(.object([:]), store: makeStore(events: events))

        #expect(output.forModel["count"]?.numberValue == 50)
        #expect(output.forModel["left_out"]?.numberValue == 12, "The result says how many more there are")
        #expect(titles(output).first == "Event 0" && titles(output).last == "Event 49", "The first 50, in time order")
        #expect(jsonText(output.forModel).contains("12 more events"))
    }

    @Test(.spec("calendar/events-the-assistant-can-t-change-are-marked"))
    func eventsTheAssistantCannotChangeAreMarked() async throws {
        let store = makeStore(events: [
            stored(
                "Board", "2026-12-10T13:00:00Z", "2026-12-10T14:00:00Z",
                attendees: [StoredAttendee(isCurrentUser: true), StoredAttendee(isCurrentUser: false)],
                organizerIsCurrentUser: true),
            stored(
                "Holiday", "2026-12-10T00:00:00Z", "2026-12-11T00:00:00Z", calendar: "holidays", allDay: true),
        ])
        let output = try await list(.object([:]), store: store)
        let flags = output.forModel["events"]?.arrayValue?.compactMap { $0["changeable"]?.boolValue }

        #expect(flags == [false, false])
        let text = jsonText(output.forModel) + jsonText(output.attachments.first?.payload ?? .null)
        #expect(!text.contains("attendee"), "Nothing says who else is on the event")
    }

    struct Seen {
        var model: String
        var card: String
        var shown: String?
    }

    /// What the model and the card each hold, as text, for one event with this location.
    private func seen(location: String) async throws -> Seen {
        let store = makeStore(events: [
            stored("Meeting", "2026-12-10T13:00:00Z", "2026-12-10T14:00:00Z", location: location)
        ])
        let output = try await list(.object([:]), store: store)
        let model = jsonText(output.forModel)
        let card = jsonText(output.attachments.first?.payload ?? .null)
        let shown = output.forModel["events"]?.arrayValue?.first?["location"]?.stringValue
        return Seen(model: model, card: card, shown: shown)
    }

    @Test(.spec("calendar/a-meeting-link-in-the-location-stays-out"))
    func aMeetingLinkStaysOut() async throws {
        let seen = try await seen(location: "https://zoom.us/j/1234567890?pwd=SECRETPWD")

        #expect(seen.shown == "Online meeting")
        for text in [seen.model, seen.card] {
            #expect(text.contains("Online meeting"))
            #expect(!text.contains("zoom.us") && !text.contains("SECRETPWD") && !text.contains("1234567890"))
        }
    }

    @Test(.spec("calendar/a-dial-in-number-in-the-location-stays-out"))
    func aDialInNumberStaysOut() async throws {
        let seen = try await seen(location: "Zoom 123 456 7890 Passcode 998877")

        #expect(seen.shown == "Online meeting")
        for text in [seen.model, seen.card] {
            #expect(text.contains("Online meeting"))
            #expect(!text.contains("456 7890") && !text.contains("998877") && !text.contains("Zoom"))
        }
    }

    @Test(.spec("calendar/a-portuguese-passcode-stays-out"))
    func aPortuguesePasscodeStaysOut() async throws {
        let seen = try await seen(location: "Reunião do Teams, ID da reunião 123 456 789 012, senha Ab12cd")

        #expect(seen.shown == "Online meeting")
        for text in [seen.model, seen.card] {
            #expect(text.contains("Online meeting"))
            #expect(!text.contains("123 456 789 012") && !text.contains("Ab12cd") && !text.contains("Teams"))
        }
    }

    @Test(.spec("calendar/an-address-keeps-its-postal-code"))
    func anAddressKeepsItsPostalCode() async throws {
        let seen = try await seen(location: "Av. Paulista 1000, 01310-100")

        #expect(seen.shown == "Av. Paulista 1000, 01310-100")
        #expect(seen.card.contains("Av. Paulista 1000, 01310-100"), "The card shows it as it is")
    }
}
