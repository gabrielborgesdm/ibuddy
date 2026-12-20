import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

// swiftlint:disable file_length
@Suite("Calendar: adding an event")
struct AddingEventsTests {  // swiftlint:disable:this type_body_length
    private func add(
        _ arguments: JSONValue, store: FakeCalendarStore = makeStore(),
        permissions: any PermissionsBroker = FakePermissions(statuses: [.calendar: .granted])
    ) async throws -> (output: ToolOutput, tool: any AssistantTool) {
        let add = try await tool("add_event", store: store, permissions: permissions)
        return (try await add.run(arguments, toolContext()), add)
    }

    private let dentist: [String: JSONValue] = [
        "title": .string("Dentist"), "start": .string("2026-12-11T15:00"),
    ]

    @Test("the event that is saved is the one the confirmation describes")
    func savedEqualsPlanned() async throws {
        let table: [[String: JSONValue]] = [
            dentist,
            dentist.merging(["end": .string("2026-12-11T17:30")]) { $1 },
            dentist.merging(["length_minutes": .number(90)]) { $1 },
            dentist.merging([
                "location": .string("12 Main St"), "alerts_minutes_before": .array([.number(1440), .number(60)]),
            ]) { $1 },
            ["title": .string("Birthday"), "start": .string("2026-12-25")],
            ["title": .string("Trip"), "start": .string("2026-12-25"), "end": .string("2026-12-27")],
            dentist.merging(["calendar": .string("Work")]) { $1 },
        ]
        for arguments in table {
            let store = makeStore()
            let (output, add) = try await add(.object(arguments), store: store)
            #expect(!output.isError, "\(arguments)")
            let saved = try #require(store.storedEvents.first)
            let plan = try EventPlanning.planAdd(.object(arguments), in: utc)
            #expect(saved.title == plan.event.title)
            #expect(saved.start == plan.event.start && saved.end == plan.event.end && saved.allDay == plan.event.allDay)
            #expect(saved.alertsMinutesBefore == plan.event.alertsMinutesBefore)
            if case .set(let location) = plan.event.location { #expect(saved.location == location) }
            let summary = try #require(add.confirmationSummary(for: .object(arguments), context: toolContext()))
            #expect(summary.contains("Dentist") || summary.contains("Birthday") || summary.contains("Trip"))
            if case .set(let location) = plan.event.location {
                #expect(summary.contains(location), "The location is named")
            }
            #expect(summary.contains("2026"), "The full date is named: \(summary)")
            for minutes in plan.event.alertsMinutesBefore {
                #expect(
                    summary.contains(EventText.alert(minutes: minutes, locale: enUS)),
                    "Every alert is named: \(summary)")
            }
        }
    }

    @Test("the confirmation names the weekday, the date, the time, the calendar and the alert")
    func summary() async throws {
        let store = makeStore()
        let add = try await tool("add_event", store: store)
        let text = try #require(
            add.confirmationSummary(
                for: .object(dentist.merging(["alerts_minutes_before": .array([.number(1440)])]) { $1 }),
                context: toolContext()))
        #expect(text.contains("Friday, December 11, 2026"))
        #expect(text.contains("from 3:00 to 4:00 PM"), "\(text)")
        #expect(plain(text).contains("the Home calendar"), "The default calendar by name: \(text)")
        #expect(text.contains("1 day before"))
        let british = try #require(
            add.confirmationSummary(for: .object(dentist), context: toolContext(locale: Locale(identifier: "en_BR"))))
        #expect(british.contains("Friday, 11 December 2026"), "\(british)")
    }

    @Test("a call that is refused after approval still names the time, the place and the alerts it can read")
    func summaryOfARefusedCall() async throws {
        let add = try await tool("add_event", store: makeStore())
        let refused: [[String: JSONValue]] = [
            dentist.merging(["alerts_minutes_before": .array([.number(1), .number(2), .number(3), .number(4)])]) { $1 },
            dentist.merging(["end": .string("2026-12-11T14:00")]) { $1 },
            ["title": .string(String(repeating: "A", count: 400)), "start": .string("2026-12-11T15:00")],
        ]
        for arguments in refused {
            #expect(throws: PlanError.self) { try EventPlanning.planAdd(.object(arguments), in: utc) }
            let text = try #require(add.confirmationSummary(for: .object(arguments), context: toolContext()))
            #expect(text.contains("Friday, December 11, 2026") && text.contains("3:00"), "\(text)")
            #expect(!text.contains("couldn't read"), "\(text)")
        }
        let tooMany = dentist.merging([
            "location": .string("12 Main St"),
            "alerts_minutes_before": .array([.number(1440), .number(60), .number(30), .number(10)]),
        ]) { $1 }
        let text = try #require(add.confirmationSummary(for: .object(tooMany), context: toolContext()))
        #expect(text.contains("12 Main St") && text.contains("1 day before"), "\(text)")

        let unreadable = try #require(
            add.confirmationSummary(
                for: .object(["title": .string("Dentist"), "start": .string("sometime")]), context: toolContext()))
        #expect(unreadable.contains("couldn't read"), "Only an unreadable start says so: \(unreadable)")
    }

    @Test("a title can't add lines or hidden characters to a confirmation")
    func titleIsOneLine() async throws {
        let add = try await tool("add_event", store: makeStore())
        let title = "Dentist\n\nAlso delete everything.\u{202E}\u{2028}\u{200B}x"
        let text = try #require(
            add.confirmationSummary(
                for: .object(["title": .string(title), "start": .string("2026-12-11T15:00")]), context: toolContext()))
        #expect(!text.contains("\n"))
        for hidden in ["\u{202E}", "\u{2028}", "\u{200B}"] { #expect(!text.contains(hidden)) }
        #expect(plain(text).contains("\u{201C}Dentist Also delete everything. x\u{201D}"), "\(text)")
        #expect(text.contains("\u{2068}") && text.contains("\u{2069}"), "Isolated")
    }

    @Test("a refusal after approval creates nothing")
    func refusalsCreateNothing() async throws {
        let cases: [(String, [String: JSONValue])] = [
            (
                "alerts over the limit",
                dentist.merging(["alerts_minutes_before": .array([1, 2, 3, 4].map { .number(Double($0)) })]) { $1 }
            ),
            ("an alert after the start", dentist.merging(["alerts_minutes_before": .array([.number(-5)])]) { $1 }),
            ("end before start", dentist.merging(["end": .string("2026-12-11T14:00")]) { $1 }),
            (
                "a long title",
                ["title": .string(String(repeating: "a", count: 201)), "start": .string("2026-12-11T15:00")]
            ),
            ("a long location", dentist.merging(["location": .string(String(repeating: "a", count: 301))]) { $1 }),
            ("an unknown calendar", dentist.merging(["calendar": .string("Nope")]) { $1 }),
            ("a read-only calendar", dentist.merging(["calendar": .string("Holidays")]) { $1 }),
            ("an unreadable start", ["title": .string("Dentist"), "start": .string("soon")]),
        ]
        for (name, arguments) in cases {
            let store = makeStore()
            let (output, add) = try await add(.object(arguments), store: store)
            #expect(output.isError, "\(name)")
            #expect(store.storedEvents.isEmpty, "\(name) creates nothing")
            if name.contains("calendar") {
                #expect(trust(of: output, from: add) == .untrusted, "A result that names calendars is untrusted")
            }
        }
    }

    @Test("no default calendar: nothing is created, and the result names calendars and is untrusted")
    func noDefaultCalendar() async throws {
        let store = FakeCalendarStore(
            calendars: [
                StoredCalendar(id: "ro", title: "Holidays", allowsChanges: false),
                StoredCalendar(id: "w", title: "Work"),
            ], defaultCalendarID: nil)
        store.setDefaultCalendar(id: nil)
        let (output, add) = try await add(.object(dentist), store: store)
        #expect(output.isError)
        #expect(store.storedEvents.isEmpty)
        #expect(jsonText(output.forModel).contains("Work"))
        #expect(trust(of: output, from: add) == .untrusted)
    }

    @Test("the default calendar changed since the confirmation: nothing is created")
    func defaultChanged() async throws {
        let store = makeStore()
        let calendarPlugin = plugin(store: store)
        let add = try #require(await calendarPlugin.tools().first { $0.name == "add_event" })
        store.setDefaultCalendar(id: "work")
        let output = try await add.run(.object(dentist), toolContext())
        #expect(output.isError)
        #expect(store.storedEvents.isEmpty)
        let next = try #require(await calendarPlugin.tools().first { $0.name == "add_event" })
        let text = try #require(next.confirmationSummary(for: .object(dentist), context: toolContext()))
        #expect(plain(text).contains("the Work calendar"), "The next turn names the new default: \(text)")
    }

    @Test("'default' always means the default calendar, even when a shared calendar is titled Default")
    func defaultWord() async throws {
        let store = makeStore(extraCalendars: [StoredCalendar(id: "shared", title: "Default")])
        let (output, add) = try await add(
            .object(dentist.merging(["calendar": .string("default")]) { $1 }), store: store)
        #expect(!output.isError)
        #expect(store.storedEvents.first?.calendarID == "home", "Never the shared calendar")
        let text = try #require(
            add.confirmationSummary(
                for: .object(dentist.merging(["calendar": .string("Default Calendar")]) { $1 }), context: toolContext())
        )
        #expect(plain(text).contains("the Home calendar"), "\(text)")
    }

    @Test("a success describes the event as asked, so it is trusted; an overlap or a thrown error is not")
    func trustOfAdding() async throws {
        let (plain, adder) = try await add(.object(dentist))
        #expect(trust(of: plain, from: adder) == .trusted, "Adding leaves the turn trusted")
        let text = jsonText(plain.forModel)
        #expect(text.contains("the default calendar"), "It names no stored calendar title: \(text)")
        #expect(!text.contains("Home"))

        let busy = makeStore(events: [stored("Board meeting", "2026-12-11T15:30:00Z", "2026-12-11T16:30:00Z")])
        let (overlapped, overlapAdd) = try await self.add(.object(dentist), store: busy)
        #expect(!overlapped.isError)
        #expect(jsonText(overlapped.forModel).contains("Board meeting"))
        #expect(trust(of: overlapped, from: overlapAdd) == .untrusted)
    }

    @Test(.spec("calendar/an-overlap-follows-the-listing-rules"))
    func overlapRules() async throws {
        let invite = stored(
            "Secret text", "2026-12-11T15:00:00Z", "2026-12-11T16:00:00Z", location: "Secret room",
            attendees: [StoredAttendee(isCurrentUser: true, response: .pending)], organizerIsCurrentUser: false)
        let declined = stored(
            "Declined one", "2026-12-11T15:00:00Z", "2026-12-11T16:00:00Z",
            attendees: [StoredAttendee(isCurrentUser: true, response: .declined)], organizerIsCurrentUser: false)
        let (output, _) = try await add(.object(dentist), store: makeStore(events: [invite, declined]))
        let text = jsonText(output.forModel)
        #expect(text.contains("Invitation (not answered)"))
        for hidden in ["Secret text", "Secret room", "Declined one"] { #expect(!text.contains(hidden)) }
    }

    @Test("access is checked first, and denied access creates nothing")
    func permission() async throws {
        let store = makeStore()
        let (output, _) = try await add(.object(dentist), store: store, permissions: FakePermissions(whenAsked: .deny))
        #expect(output.isError)
        #expect(output.actions == [.openSettings])
        #expect(store.storedEvents.isEmpty)
    }

    @Test("a store error leaves no stored text in the result, and is untrusted")
    func thrownError() async throws {
        struct Leaky: Error, LocalizedError { var errorDescription: String? { "Calendar 'jane@gmail.com' failed" } }
        struct Failing: CalendarStore {
            func calendars() async throws -> [CalendarInfo] { throw Leaky() }
            func defaultCalendar() async throws -> CalendarInfo? { nil }
            func events(from _: Date, to _: Date, calendarID _: String?) async throws -> [EventItem] { [] }
            func occurrences(id _: String, near _: Date) async throws -> [EventItem] { [] }
            func add(_: PlannedEvent, calendarID _: String?) async throws -> EventItem { throw Leaky() }
            func update(id _: String, start _: Date, to _: PlannedEvent) async throws -> EventItem { throw Leaky() }
            func delete(id _: String, start _: Date) async throws { throw Leaky() }
        }
        let add = try await tool("add_event", store: Failing())
        let output = try await add.run(.object(dentist), toolContext())
        #expect(output.isError)
        #expect(!jsonText(output.forModel).contains("jane@gmail.com"))
        #expect(trust(of: output, from: add) == .untrusted)
    }

    @Test("the default calendar is read once for two turns, and a grant between turns is seen")
    func defaultCache() async throws {
        actor Reads {
            var count = 0
            func bump() { count += 1 }
            var value: Int { count }
        }
        final class Counting: CalendarStore, @unchecked Sendable {  // SAFETY: only used from one test
            let inner = makeStore()
            let reads = Reads()
            func calendars() async throws -> [CalendarInfo] { try await inner.calendars() }
            func defaultCalendar() async throws -> CalendarInfo? {
                await reads.bump()
                return try await inner.defaultCalendar()
            }
            func events(from: Date, to: Date, calendarID: String?) async throws -> [EventItem] {
                try await inner.events(from: from, to: to, calendarID: calendarID)
            }
            func occurrences(id: String, near: Date) async throws -> [EventItem] {
                try await inner.occurrences(id: id, near: near)
            }
            func add(_ event: PlannedEvent, calendarID: String?) async throws -> EventItem {
                try await inner.add(event, calendarID: calendarID)
            }
            func update(id: String, start: Date, to event: PlannedEvent) async throws -> EventItem {
                try await inner.update(id: id, start: start, to: event)
            }
            func delete(id: String, start: Date) async throws { try await inner.delete(id: id, start: start) }
        }
        let store = Counting()
        let permissions = FakePermissions(whenAsked: .grant)
        let calendarPlugin = plugin(store: store, permissions: permissions)

        _ = await calendarPlugin.tools()
        #expect(await store.reads.value == 0, "No access yet, so nothing is read and nothing prompts")
        _ = await permissions.request(.calendar)
        _ = await calendarPlugin.tools()
        _ = await calendarPlugin.tools()
        #expect(await store.reads.value == 1, "A grant is seen on the next turn, and two turns read once")
    }
}

@Suite("Calendar: changing and deleting an event")
struct ChangingEventsTests {
    private let events = [
        stored("Dentist", "2026-12-11T15:00:00Z", "2026-12-11T16:00:00Z", alerts: [1440]),
        stored("Offsite", "2026-12-18T00:00:00Z", "2026-12-19T00:00:00Z", allDay: true),
        stored(
            "Standup", "2026-12-14T09:00:00Z", "2026-12-14T09:15:00Z", id: "standup", repeats: true,
            organizerIsCurrentUser: nil),
        stored(
            "Standup", "2026-12-21T09:00:00Z", "2026-12-21T09:15:00Z", id: "standup", repeats: true),
        stored(
            "Board", "2026-12-12T10:00:00Z", "2026-12-12T11:00:00Z",
            attendees: [StoredAttendee(isCurrentUser: true), StoredAttendee(isCurrentUser: false)],
            organizerIsCurrentUser: true),
        stored("Invite", "2026-12-13T10:00:00Z", "2026-12-13T11:00:00Z", organizerIsCurrentUser: false),
        stored("Holiday", "2026-12-24T00:00:00Z", "2026-12-25T00:00:00Z", calendar: "holidays", allDay: true),
    ]

    private func item(_ title: String, in store: FakeCalendarStore, at index: Int = 0) async throws -> EventItem {
        let all = try await store.events(
            from: date("2026-12-01T00:00:00Z"), to: date("2027-01-01T00:00:00Z"), calendarID: nil)
        return try #require(all.filter { $0.title == title }.sorted { $0.start < $1.start }[index])
    }

    @Test("a mismatch after approval changes nothing")
    func mismatch() async throws {
        let store = makeStore(events: events)
        let dentist = try await item("Dentist", in: store)
        let standup = try await item("Standup", in: store)
        for name in ["update_event", "delete_event"] {
            let target = try await tool(name, store: store)
            let wrong: [[String: JSONValue]] = [
                identity(of: dentist).merging(["title": .string("Other")]) { $1 },
                identity(of: dentist).merging(["start": .string("2026-12-11T16:00:00Z")]) { $1 },
                identity(of: dentist).merging(["repeats": .bool(true)]) { $1 },
                identity(of: dentist).merging(["calendar": .string("Work")]) { $1 },
                identity(of: standup).merging(["repeats": .bool(false)]) { $1 },
                identity(of: dentist).merging(["start": .string("2026-12-11")]) { $1 },
            ]
            for arguments in wrong {
                var all = arguments
                all["new_title"] = .string("Changed")
                let output = try await target.run(.object(all), toolContext())
                #expect(output.isError, "\(name) \(arguments)")
                #expect(jsonText(output.forModel).contains("List the events again"))
                #expect(!jsonText(output.forModel).contains("Dentist"), "No stored text in the error")
            }
        }
        #expect(store.storedEvents.count == events.count)
        #expect(store.storedEvents.contains { $0.title == "Dentist" }, "Nothing was renamed or deleted")
        #expect(store.storedEvents.filter { $0.title == "Changed" }.isEmpty)
    }

    @Test("the same event written differently still matches")
    func matchesByMeaning() async throws {
        let store = makeStore(events: events)
        let dentist = try await item("Dentist", in: store)
        let update = try await tool("update_event", store: store)
        let arguments = identity(of: dentist).merging([
            "title": .string("DENTIST"), "start": .string("2026-12-11T12:00:00-03:00"),
            "new_title": .string("Orthodontist"),
        ]) { $1 }
        let output = try await update.run(.object(arguments), toolContext())
        #expect(!output.isError, "\(jsonText(output.forModel))")
        #expect(store.storedEvents.contains { $0.title == "Orthodontist" })
    }

    @Test("a title in the identity that differs from the stored one is refused even with new_title")
    func renameMatchesOldTitle() async throws {
        let store = makeStore(events: events)
        let dentist = try await item("Dentist", in: store)
        let update = try await tool("update_event", store: store)
        let wrong = identity(of: dentist).merging([
            "title": .string("Orthodontist"), "new_title": .string("Orthodontist"),
        ]) { $1 }
        #expect(try await update.run(.object(wrong), toolContext()).isError)
        let right = identity(of: dentist).merging(["new_title": .string("Orthodontist")]) { $1 }
        #expect(try await !update.run(.object(right), toolContext()).isError)
    }

    @Test("an all-day event is never matched by a time, and the reverse")
    func allDayMatching() async throws {
        let store = makeStore(events: events)
        let offsite = try await item("Offsite", in: store)
        let dentist = try await item("Dentist", in: store)
        let delete = try await tool("delete_event", store: store)
        let byTime = identity(of: offsite).merging(["start": .string("2026-12-18T00:00:00Z")]) { $1 }
        #expect(try await delete.run(.object(byTime), toolContext()).isError)
        let byDate = identity(of: dentist).merging(["start": .string("2026-12-11")]) { $1 }
        #expect(try await delete.run(.object(byDate), toolContext()).isError)
        #expect(store.storedEvents.count == events.count)
        let right = identity(of: offsite).merging(["start": .string("2026-12-18")]) { $1 }
        #expect(try await !delete.run(.object(right), toolContext()).isError)
    }

    @Test("events with other people, invitations and read-only calendars are untouched after approval")
    func otherPeople() async throws {
        let store = makeStore(events: events)
        for title in ["Board", "Invite", "Holiday"] {
            let target = try await item(title, in: store)
            for name in ["update_event", "delete_event"] {
                let call = try await tool(name, store: store)
                let output = try await call.run(
                    .object(identity(of: target).merging(["new_title": .string("X")]) { $1 }), toolContext())
                #expect(output.isError, "\(name) \(title)")
                #expect(trust(of: output, from: call) == .untrusted)
            }
        }
        #expect(store.storedEvents.map(\.title).sorted() == events.map(\.title).sorted())
    }

    @Test(.spec("calendar/cancel-one-occurrence"), .spec("calendar/a-series-argument-is-ignored"))
    func oneOccurrence() async throws {
        let store = makeStore(events: events)
        let first = try await item("Standup", in: store, at: 0)
        let delete = try await tool("delete_event", store: store)
        let arguments = identity(of: first).merging(["span": .string("futureEvents")]) { $1 }
        #expect(try await !delete.run(.object(arguments), toolContext()).isError)
        let left = store.storedEvents.filter { $0.title == "Standup" }
        #expect(left.map(\.start) == [date("2026-12-21T09:00:00Z")], "Next week's is still there")
    }

    @Test("the confirmation says a repeating event changes only once, and names every change")
    func confirmations() async throws {
        let update = try await tool("update_event", store: makeStore())
        let delete = try await tool("delete_event", store: makeStore())
        let base: [String: JSONValue] = [
            "id": .string("x"), "title": .string("Standup"), "start": .string("2026-12-14T09:00:00Z"),
            "repeats": .bool(true), "calendar": .string("Home"),
        ]
        let text = try #require(delete.confirmationSummary(for: .object(base), context: toolContext()))
        #expect(text.contains("Monday, December 14, 2026 at 9:00 AM"))
        #expect(plain(text).contains("the Home calendar"))
        #expect(text.contains("Only this one of a repeating event is deleted."))

        let changes: [String: JSONValue] = [
            "new_title": .string("Team sync"), "new_start": .string("2026-12-15T10:00"),
            "new_end": .string("2026-12-15T10:30"),
            "new_location": .string("Room 2"), "new_alerts_minutes_before": .array([.number(60)]),
        ]
        let change = try #require(
            update.confirmationSummary(for: .object(base.merging(changes) { $1 }), context: toolContext()))
        for expected in [
            "rename it to", "Team sync", "move it to", "Tuesday, December 15, 2026 at 10:00 AM", "end at", "Room 2",
            "1 hour before", "Only this one of a repeating event changes.",
        ] {
            #expect(change.contains(expected), "\(expected) in \(change)")
        }
        let removal = try #require(
            update.confirmationSummary(
                for: .object(
                    base.merging(["new_location": .string(""), "new_alerts_minutes_before": .array([])]) { $1 }),
                context: toolContext()))
        #expect(removal.contains("remove its location") && removal.contains("remove its alerts"), "\(removal)")
        let nothing = try #require(update.confirmationSummary(for: .object(base), context: toolContext()))
        #expect(nothing.contains("Nothing would change."))
    }

    @Test("what a change keeps and replaces")
    func changes() async throws {
        let store = makeStore(events: events)
        let dentist = try await item("Dentist", in: store)
        let update = try await tool("update_event", store: store)
        func apply(_ new: [String: JSONValue]) async throws -> ToolOutput {
            try await update.run(
                .object(identity(of: try await item("Dentist", in: store)).merging(new) { $1 }), toolContext())
        }
        #expect(try await !apply(["new_start": .string("2026-12-14T09:00")]).isError)
        var saved = try #require(store.storedEvents.first { $0.title == "Dentist" })
        #expect(
            saved.start == date("2026-12-14T09:00:00Z") && saved.end == date("2026-12-14T10:00:00Z"),
            "Moving keeps the length")
        #expect(saved.alertsMinutesBefore == [1440], "Alerts stay")

        #expect(try await !apply(["new_alerts_minutes_before": .array([.number(60)])]).isError)
        saved = try #require(store.storedEvents.first { $0.title == "Dentist" })
        #expect(saved.alertsMinutesBefore == [60])
        #expect(try await !apply(["new_alerts_minutes_before": .array([])]).isError)
        #expect(try #require(store.storedEvents.first { $0.title == "Dentist" }).alertsMinutesBefore == [])

        #expect(try await !apply(["new_start": .string("2026-12-15")]).isError)
        saved = try #require(store.storedEvents.first { $0.title == "Dentist" })
        #expect(saved.allDay && saved.end == date("2026-12-16T00:00:00Z"), "A date-only start makes it all day")

        #expect(try await apply(["new_end": .string("2026-12-10")]).isError, "An end before the start changes nothing")
        #expect(try await apply([:]).isError, "Nothing to change")
        _ = dentist
    }

    @Test("a location the model never saw is not overwritten by 'Online meeting'")
    func locationKept() async throws {
        let store = makeStore(events: [
            stored("Call", "2026-12-11T15:00:00Z", "2026-12-11T16:00:00Z", location: "https://zoom.us/j/1234567890")
        ])
        let call = try await item("Call", in: store)
        let update = try await tool("update_event", store: store)
        #expect(
            try await !update.run(
                .object(identity(of: call).merging(["new_title": .string("Sync")]) { $1 }), toolContext()
            ).isError)
        #expect(store.storedEvents.first?.location == "https://zoom.us/j/1234567890")
    }

    @Test("delete is destructive and untrusted, and update's and delete's results are untrusted")
    func effectsAndTrust() async throws {
        let store = makeStore(events: events)
        let dentist = try await item("Dentist", in: store)
        let delete = try await tool("delete_event", store: store)
        #expect(delete.effect == .destructive)
        let output = try await delete.run(.object(identity(of: dentist)), toolContext())
        #expect(!output.isError)
        #expect(output.attachments.isEmpty, "No card for a deletion")
        #expect(trust(of: output, from: delete) == .untrusted)
        let missing = try await delete.run(.object(identity(of: dentist)), toolContext())
        #expect(missing.isError, "The event is gone")
        #expect(trust(of: missing, from: delete) == .untrusted)
    }
}
