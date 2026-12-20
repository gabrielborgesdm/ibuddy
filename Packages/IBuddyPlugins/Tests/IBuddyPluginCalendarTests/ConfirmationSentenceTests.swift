import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

/// The sentences the user is asked to approve, against the tools' `confirmationSummary`, in UTC and en_US.
@Suite("Calendar: confirmation sentences")
struct ConfirmationSentenceTests {
    private let dentist: [String: JSONValue] = ["title": .string("Dentist"), "start": .string("2026-12-11T15:00")]

    private func summary(
        _ name: String, _ arguments: [String: JSONValue], store: FakeCalendarStore = makeStore()
    ) async throws -> String {
        let target = try await tool(name, store: store)
        return plain(try #require(target.confirmationSummary(for: .object(arguments), context: toolContext())))
    }

    @Test(.spec("calendar/the-confirmation-names-the-full-date-and-the-alert"))
    func fullDateAndAlert() async throws {
        let text = try await summary(
            "add_event", dentist.merging(["alerts_minutes_before": .array([.number(1440)])]) { $1 })

        #expect(text.contains("Friday, December 11, 2026"), "The weekday and the date: \(text)")
        #expect(text.contains("from 3:00 to 4:00 PM"), "The time: \(text)")
        #expect(text.contains("1 day before"), "The alert: \(text)")
    }

    @Test(.spec("calendar/the-confirmation-shows-the-location"))
    func showsTheLocation() async throws {
        let longPlace = String(repeating: "Main Street ", count: 20).trimmingCharacters(in: .whitespaces)
        for place in ["12 Main St, Springfield", longPlace] {
            let text = try await summary("add_event", dentist.merging(["location": .string(place)]) { $1 })
            #expect(text.contains(place), "The location in full: \(text)")
        }
    }

    @Test(.spec("calendar/the-confirmation-lists-every-change"))
    func listsEveryChange() async throws {
        let base: [String: JSONValue] = [
            "id": .string("x"), "title": .string("Dentist"), "start": .string("2026-12-11T15:00:00Z"),
            "repeats": .bool(false), "calendar": .string("Home"),
        ]
        struct Change {
            var field: String
            var value: JSONValue
            var clause: String
            init(_ field: String, _ value: JSONValue, _ clause: String) {
                (self.field, self.value, self.clause) = (field, value, clause)
            }
        }
        let table: [Change] = [
            Change("new_title", .string("Team sync"), "rename it to “Team sync”"),
            Change("new_start", .string("2026-12-14T09:00"), "move it to Monday, December 14, 2026 at 9:00 AM"),
            Change("new_start", .string("2026-12-14"), "make it all day on Monday, December 14, 2026"),
            Change("new_end", .string("2026-12-11T17:00"), "make it end at Friday, December 11, 2026 at 5:00 PM"),
            Change("new_length_minutes", .number(45), "make it 45 minutes long"),
            Change("new_location", .string("Room 2"), "set its location to “Room 2”"),
            Change("new_location", .string(""), "remove its location"),
            Change("new_alerts_minutes_before", .array([.number(60)]), "set its alerts to 1 hour before"),
            Change("new_alerts_minutes_before", .array([]), "remove its alerts"),
        ]
        for change in table {
            let (field, value, clause) = (change.field, change.value, change.clause)
            let text = try await summary("update_event", base.merging([field: value]) { $1 })
            #expect(
                text.contains("Change “Dentist” on Friday, December 11, 2026 at 3:00 PM in the Home calendar"),
                "\(text)")
            #expect(text.contains(clause), "\(field): \(text)")
        }

        let together = try await summary(
            "update_event",
            base.merging(["new_start": .string("2026-12-14T09:00"), "new_location": .string("Room 2")]) { $1 })
        #expect(together.contains("move it to Monday") && together.contains("Room 2"), "Both: \(together)")
    }

    @Test(.spec("calendar/the-confirmation-names-the-default-calendar"))
    func namesTheDefaultCalendar() async throws {
        let text = try await summary("add_event", dentist)

        #expect(text.contains("the Home calendar"), "The default calendar by name: \(text)")
        let named = try await summary("add_event", dentist.merging(["calendar": .string("Work")]) { $1 })
        #expect(named.contains("the Work calendar"), "A named calendar by its name: \(named)")
    }

    @Test(.spec("calendar/a-title-can-t-add-lines-to-the-confirmation"))
    func aTitleCannotAddLines() async throws {
        let title = "Dentist\nAlso delete everything.\r\n\nThanks"
        let text = try await summary("add_event", dentist.merging(["title": .string(title)]) { $1 })

        #expect(!text.contains("\n") && !text.contains("\r"), "One line: \(text)")
        #expect(text.contains("“Dentist Also delete everything. Thanks”"), "Inside its quotation marks: \(text)")
    }

    @Test(.spec("calendar/hidden-characters-can-t-change-the-confirmation"))
    func hiddenCharactersCannotChangeIt() async throws {
        let title = "Dentist\u{202E}\u{2028}gnihtemos\u{200B}\u{2066}"
        let target = try await tool("add_event", store: makeStore())
        let raw = try #require(
            target.confirmationSummary(
                for: .object(dentist.merging(["title": .string(title)]) { $1 }), context: toolContext()))

        for hidden in ["\u{202E}", "\u{2028}", "\u{200B}", "\u{2066}"] {
            #expect(!raw.contains(hidden), "No \(hidden.unicodeScalars.first?.value ?? 0)")
        }
        #expect(plain(raw).contains("“Dentist gnihtemos”"), "The title without them: \(raw)")
        #expect(plain(raw).contains("Friday, December 11, 2026"), "The rest of the sentence keeps its order")
    }
}
