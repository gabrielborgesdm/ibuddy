import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

// swiftlint:disable file_length
/// Changing and deleting events, through the orchestrator with a scripted model and a scripted confirmation.
@Suite("Calendar: changing and deleting, through the agent")
struct ChangingScenarioTests {  // swiftlint:disable:this type_body_length
    private let approve = ConfirmationAnswer.approve(alwaysAllow: false)

    private func events() -> [StoredEvent] {
        [
            stored("Dentist", "2026-12-11T15:00:00Z", "2026-12-11T16:00:00Z", alerts: [1440]),
            stored("Offsite", "2026-12-18T00:00:00Z", "2026-12-19T00:00:00Z", allDay: true),
            stored("Standup", "2026-12-14T09:00:00Z", "2026-12-14T09:15:00Z", id: "standup", repeats: true),
            stored("Standup", "2026-12-21T09:00:00Z", "2026-12-21T09:15:00Z", id: "standup", repeats: true),
            stored(
                "Board", "2026-12-12T10:00:00Z", "2026-12-12T11:00:00Z",
                attendees: [StoredAttendee(isCurrentUser: true), StoredAttendee(isCurrentUser: false)],
                organizerIsCurrentUser: true),
            stored("Invite", "2026-12-13T10:00:00Z", "2026-12-13T11:00:00Z", organizerIsCurrentUser: false),
            stored("Holiday", "2026-12-24T00:00:00Z", "2026-12-25T00:00:00Z", calendar: "holidays", allDay: true),
        ]
    }

    /// The identity arguments of the `index`th event titled `title`, as `list_events` gave them.
    private func identityArguments(
        _ title: String, in store: FakeCalendarStore, at index: Int = 0
    ) async throws -> [String: JSONValue] {
        let all = try await store.events(
            from: date("2026-12-01T00:00:00Z"), to: date("2027-01-01T00:00:00Z"), calendarID: nil)
        let item = try #require(all.filter { $0.title == title }.sorted { $0.start < $1.start }[index])
        var arguments = identity(of: item)
        if item.allDay { arguments["start"] = .string(EventDates.isoDay(item.start, in: utc)) }
        return arguments
    }

    private func update(_ identity: [String: JSONValue], _ new: [String: JSONValue]) -> MockResponse {
        .toolCall(name: "update_event", arguments: .object(identity.merging(new) { $1 }))
    }

    private func delete(_ identity: [String: JSONValue]) -> MockResponse {
        .toolCall(name: "delete_event", arguments: .object(identity))
    }

    private func current(_ title: String, in store: FakeCalendarStore) throws -> StoredEvent {
        try #require(store.storedEvents.first { $0.title == title })
    }

    // MARK: Changing

    @Test(.spec("calendar/move-an-event"))
    func moveAnEvent() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let run = try await calendarTurn(
            "move the dentist to Monday at 9", calls: [update(dentist, ["new_start": .string("2026-12-14T09:00")])],
            store: store, answers: [approve])

        let moved = try current("Dentist", in: store)
        #expect(moved.start == date("2026-12-14T09:00:00Z"), "Monday at 9:00")
        #expect(moved.end == date("2026-12-14T10:00:00Z"), "It keeps its length")
        let card = try #require(run.runs.first?.attachments.first, "A card shows the changed event")
        #expect(card.payload["events"]?.arrayValue?.first?["title"]?.stringValue == "Dentist")
    }

    @Test(.spec("calendar/change-event-denied"))
    func changeEventDenied() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let before = store.storedEvents
        let run = try await calendarTurn(
            calls: [update(dentist, ["new_title": .string("Orthodontist")])], store: store, answers: [.deny])

        #expect(store.storedEvents == before, "The event is unchanged")
        #expect(run.results.first?.isError == true)
        #expect(run.results.first?.content.localizedCaseInsensitiveContains("declined") == true)
    }

    @Test(.spec("calendar/rename-an-event"))
    func renameAnEvent() async throws {
        let store = makeStore(events: events())
        let standup = try await identityArguments("Dentist", in: store)
        _ = try await calendarTurn(
            calls: [update(standup, ["new_title": .string("Team sync")])], store: store, answers: [approve])

        let renamed = try #require(store.storedEvents.first { $0.title == "Team sync" })
        #expect(renamed.start == date("2026-12-11T15:00:00Z") && renamed.end == date("2026-12-11T16:00:00Z"))
    }

    @Test(.spec("calendar/nothing-to-change"))
    func nothingToChange() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let before = store.storedEvents
        let run = try await calendarTurn(calls: [update(dentist, [:])], store: store, answers: [approve])

        #expect(run.presenter.requests.first?.summary.contains("Nothing would change.") == true)
        #expect(store.storedEvents == before)
        #expect(run.results.first?.isError == true)
        #expect(run.results.first?.content.contains("Nothing was asked to change") == true)
    }

    @Test(.spec("calendar/change-the-alerts"))
    func changeTheAlerts() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        _ = try await calendarTurn(
            calls: [update(dentist, ["new_alerts_minutes_before": .array([.number(60)])])], store: store,
            answers: [approve])

        #expect(try current("Dentist", in: store).alertsMinutesBefore == [60], "Exactly one alert, an hour before")
    }

    @Test(.spec("calendar/remove-the-alerts"))
    func removeTheAlerts() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        _ = try await calendarTurn(
            calls: [update(dentist, ["new_alerts_minutes_before": .array([])])], store: store, answers: [approve])

        let saved = try current("Dentist", in: store)
        #expect(saved.alertsMinutesBefore.isEmpty)
        #expect(saved.start == date("2026-12-11T15:00:00Z") && saved.end == date("2026-12-11T16:00:00Z"))
    }

    @Test(.spec("calendar/make-an-event-all-day"))
    func makeAnEventAllDay() async throws {
        let store = makeStore(events: [stored("Offsite", "2026-12-18T10:00:00Z", "2026-12-18T11:00:00Z")])
        let offsite = try await identityArguments("Offsite", in: store)
        _ = try await calendarTurn(
            calls: [update(offsite, ["new_start": .string("2026-12-18")])], store: store, answers: [approve])

        let saved = try current("Offsite", in: store)
        #expect(saved.allDay)
        #expect(saved.start == date("2026-12-18T00:00:00Z") && saved.end == date("2026-12-19T00:00:00Z"))
    }

    @Test(.spec("calendar/new-end-before-the-start"))
    func newEndBeforeTheStart() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let before = store.storedEvents
        let run = try await calendarTurn(
            calls: [update(dentist, ["new_end": .string("2026-12-11T14:00")])], store: store, answers: [approve])

        #expect(store.storedEvents == before)
        #expect(run.results.first?.isError == true)
        #expect(run.results.first?.content.contains("end must be after the start") == true)
    }

    @Test(.spec("calendar/too-many-alerts-in-a-change"))
    func tooManyAlertsInAChange() async throws {
        for alerts: [JSONValue] in [[.number(10), .number(20), .number(30), .number(40)], [.number(-5)]] {
            let store = makeStore(events: events())
            let dentist = try await identityArguments("Dentist", in: store)
            let before = store.storedEvents
            let run = try await calendarTurn(
                calls: [update(dentist, ["new_alerts_minutes_before": .array(alerts)])], store: store,
                answers: [approve])

            #expect(store.storedEvents == before, "The event is not changed")
            #expect(run.results.first?.isError == true)
            let text = run.results.first?.content ?? ""
            #expect(text.contains("at most 3 alerts") || text.contains("whole number of minutes"), "\(text)")
        }
    }

    @Test(.spec("calendar/a-new-title-that-is-too-long"))
    func aNewTitleThatIsTooLong() async throws {
        for new in [
            ["new_title": JSONValue.string(String(repeating: "a", count: 201))],
            ["new_location": .string(String(repeating: "b", count: 301))],
        ] {
            let store = makeStore(events: events())
            let dentist = try await identityArguments("Dentist", in: store)
            let before = store.storedEvents
            let run = try await calendarTurn(calls: [update(dentist, new)], store: store, answers: [approve])

            #expect(store.storedEvents == before)
            #expect(run.results.first?.isError == true)
            let text = run.results.first?.content ?? ""
            #expect(text.contains("200 characters") || text.contains("300 characters"), "\(text)")
        }
    }

    @Test(.spec("calendar/changing-an-event-makes-later-writes-confirm"))
    func changingAnEventMakesLaterWritesConfirm() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let run = try await calendarTurn(
            calls: [
                update(dentist, ["new_title": .string("Orthodontist")]),
                call("add_event", ["title": .string("Lunch"), "start": .string("2026-12-11T12:00")]),
            ], store: store, answers: [approve, approve], alwaysAllow: ["add_event"])

        #expect(run.presenter.requests.count == 2, "The always-allowed add is confirmed after a change")
        #expect(run.presenter.requests.last?.toolID.toolName == "add_event")
        #expect(run.presenter.requests.last?.reason == .untrustedContent)
    }

    // MARK: Matching the event

    @Test(.spec("calendar/the-model-names-the-wrong-event"), .spec("calendar/deleting-names-the-stored-event"))
    func theModelNamesTheWrongEvent() async throws {
        for name in ["update_event", "delete_event"] {
            let store = makeStore(events: events())
            let dentist = try await identityArguments("Dentist", in: store)
            let before = store.storedEvents
            for wrong in [
                ["title": JSONValue.string("Other")], ["start": .string("2026-12-11T16:00:00Z")],
                ["repeats": .bool(true)], ["calendar": .string("Work")],
            ] {
                let arguments = dentist.merging(wrong) { $1 }.merging(["new_title": .string("X")]) { $1 }
                let run = try await calendarTurn(
                    calls: [.toolCall(name: name, arguments: .object(arguments))], store: store, answers: [approve])

                #expect(store.storedEvents == before, "\(name) \(wrong): nothing is changed or deleted")
                #expect(run.results.first?.isError == true)
                #expect(run.results.first?.content.contains("List the events again") == true)
            }
        }
    }

    @Test(.spec("calendar/the-same-event-written-differently"))
    func theSameEventWrittenDifferently() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        _ = try await calendarTurn(
            calls: [
                update(
                    dentist,
                    [
                        "title": .string("DENTIST"), "start": .string("2026-12-11T12:00:00-03:00"),
                        "new_title": .string("Orthodontist"),
                    ])
            ], store: store, answers: [approve])

        #expect(store.storedEvents.contains { $0.title == "Orthodontist" }, "It was matched and changed")
    }

    @Test(.spec("calendar/an-all-day-event-isn-t-matched-by-a-time"))
    func anAllDayEventIsNotMatchedByATime() async throws {
        let store = makeStore(events: events())
        let offsite = try await identityArguments("Offsite", in: store)
        let run = try await calendarTurn(
            calls: [delete(offsite.merging(["start": .string("2026-12-18T00:00:00Z")]) { $1 })], store: store,
            answers: [approve])

        #expect(store.storedEvents.contains { $0.title == "Offsite" }, "Nothing is deleted")
        #expect(run.results.first?.isError == true)
        #expect(run.results.first?.content.contains("List the events again") == true)
    }

    @Test(.spec("calendar/the-event-is-gone"))
    func theEventIsGone() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let gone = dentist.merging(["id": .string("0123456789abcdef")]) { $1 }
        let before = store.storedEvents
        let run = try await calendarTurn(
            calls: [update(gone, ["new_title": .string("X")])], store: store, answers: [approve])

        #expect(store.storedEvents == before)
        #expect(run.results.first?.isError == true)
        #expect(run.results.first?.content.localizedCaseInsensitiveContains("found") == true, "It says so")
    }

    // MARK: Deleting

    @Test(.spec("calendar/delete-approved"))
    func deleteApproved() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let run = try await calendarTurn(
            "cancel my dentist appointment", calls: [delete(dentist)], store: store, answers: [approve])

        #expect(!store.storedEvents.contains { $0.title == "Dentist" }, "The event no longer exists")
        #expect(run.results.first?.content.contains("Dentist") == true, "It says which event was deleted")
        #expect(run.runs.first?.attachments.isEmpty == true, "No card is shown")
    }

    @Test(.spec("calendar/delete-denied"))
    func deleteDenied() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let run = try await calendarTurn(calls: [delete(dentist)], store: store, answers: [.deny])

        #expect(store.storedEvents.contains { $0.title == "Dentist" }, "The event still exists")
        #expect(run.results.first?.content.localizedCaseInsensitiveContains("declined") == true)
    }

    @Test(.spec("calendar/no-always-allow"))
    func noAlwaysAllow() async throws {
        let store = makeStore(events: events())
        let dentist = try await identityArguments("Dentist", in: store)
        let run = try await calendarTurn(calls: [delete(dentist)], store: store, answers: [.deny])

        let request = try #require(run.presenter.requests.first)
        #expect(!request.allowsAlwaysAllow, "No always allow is offered")
        #expect(request.isDestructive, "The confirmation is marked as a deletion")
    }

    // MARK: Other people

    @Test(.spec("calendar/a-meeting-with-attendees"))
    func aMeetingWithAttendees() async throws {
        let store = makeStore(events: events())
        let run = try await calendarTurn(
            "cancel the board meeting", calls: [call("list_events", ["from": .string("2026-12-12")])], store: store)

        let listing = try #require(run.results.first?.content)
        #expect(listing.contains("\"changeable\":false") || listing.contains("\"changeable\" : false"), "\(listing)")
        #expect(run.presenter.requests.isEmpty, "The model is told, so it doesn't ask to change it")
        #expect(
            run.provider.requests.first?.tools.first { $0.name == "delete_event" }?.description.contains(
                "changeable: false") == true)
    }

    @Test(.spec("calendar/a-meeting-with-attendees-called-anyway"), .spec("calendar/an-invitation-from-someone-else"))
    func calledAnyway() async throws {
        for title in ["Board", "Invite"] {
            for name in ["update_event", "delete_event"] {
                let store = makeStore(events: events())
                let target = try await identityArguments(title, in: store)
                let before = store.storedEvents
                let arguments = target.merging(["new_title": .string("X")]) { $1 }
                let run = try await calendarTurn(
                    calls: [.toolCall(name: name, arguments: .object(arguments))], store: store, answers: [approve])

                #expect(store.storedEvents == before, "\(name) \(title): nothing is changed")
                #expect(run.results.first?.isError == true)
                #expect(
                    run.results.first?.content.contains("Events with other people have to be changed in Calendar")
                        == true)
            }
        }
    }

    @Test(.spec("calendar/a-read-only-calendar"))
    func aReadOnlyCalendar() async throws {
        for name in ["update_event", "delete_event"] {
            let store = makeStore(events: events())
            let holiday = try await identityArguments("Holiday", in: store)
            let before = store.storedEvents
            let arguments = holiday.merging(["new_title": .string("X")]) { $1 }
            let run = try await calendarTurn(
                calls: [.toolCall(name: name, arguments: .object(arguments))], store: store, answers: [approve])

            #expect(store.storedEvents == before)
            #expect(run.results.first?.isError == true)
            #expect(run.results.first?.content.contains("That calendar can't be changed") == true)
        }
    }

    // MARK: Repeating events

    @Test(.spec("calendar/confirmation-says-it-repeats"))
    func confirmationSaysItRepeats() async throws {
        let store = makeStore(events: events())
        let standup = try await identityArguments("Standup", in: store)
        let deleted = try await calendarTurn(calls: [delete(standup)], store: store, answers: [.deny])
        #expect(
            deleted.presenter.requests.first?.summary.contains("Only this one of a repeating event is deleted.") == true
        )

        let changed = try await calendarTurn(
            calls: [update(standup, ["new_title": .string("Sync")])], store: store, answers: [.deny])
        #expect(
            changed.presenter.requests.first?.summary.contains("Only this one of a repeating event changes.") == true)
    }

    @Test(.spec("calendar/a-repeating-event-called-as-a-single-one"))
    func aRepeatingEventCalledAsASingleOne() async throws {
        let store = makeStore(events: events())
        let standup = try await identityArguments("Standup", in: store).merging(["repeats": .bool(false)]) { $1 }
        let before = store.storedEvents
        let run = try await calendarTurn(calls: [delete(standup)], store: store, answers: [approve])

        #expect(
            run.presenter.requests.first?.summary.contains("repeating") == false,
            "The confirmation the user approved doesn't mention repeating")
        #expect(store.storedEvents == before, "Nothing is deleted")
        #expect(run.results.first?.content.contains("List the events again") == true)
    }

    @Test(.spec("calendar/asked-to-change-the-whole-series"))
    func askedToChangeTheWholeSeries() async throws {
        let store = makeStore(events: events())
        let delete = try await tool("delete_event", store: store)
        let update = try await tool("update_event", store: store)

        for target in [delete, update] {
            let schema = String(bytes: try JSONEncoder().encode(target.parameters), encoding: .utf8) ?? ""
            for word in ["span", "series", "future", "every_occurrence"] {
                #expect(!schema.contains("\"\(word)"), "\(target.name) offers no way to reach a series (\(word))")
            }
            #expect(
                target.description.contains("Only one occurrence of a repeating event"),
                "It says so: \(target.description)")
        }
    }
}
