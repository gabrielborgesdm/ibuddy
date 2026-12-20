import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import Testing

@testable import IBuddy

/// What Siri says for the calendar intent, built from what happened.
@Suite("Calendar intent: what Siri says")
struct CalendarEventSiriTests {
    private let addEvent = CalendarEventSiri.addEvent

    private func addedCard() -> IBuddyPluginSDK.Attachment {
        let start = Date(timeIntervalSince1970: 1_797_000_000)
        let row: JSONValue = .object([
            "id": .string("e1"), "title": .string("Dentist"), "calendar": .string("Home"),
            "calendar_id": .string("default"), "start_at": .number(start.timeIntervalSince1970),
            "end_at": .number(start.addingTimeInterval(3_600).timeIntervalSince1970),
            "alerts_minutes_before": .array([.number(1440)]),
        ])
        return IBuddyPluginSDK.Attachment(
            kind: "calendar.card", title: "Added to Calendar",
            payload: .object(["kind": .string("added"), "events": .array([row])]))
    }

    private func outcome(failed: Bool = false, attachments: [IBuddyPluginSDK.Attachment] = []) -> ToolOutcome {
        ToolOutcome(toolID: addEvent, effect: .write, policy: .initial, failed: failed, attachments: attachments)
    }

    @Test("an event added before the time ran out is reported, then IBuddy's line, never the model's words")
    func addedBeforeTheHandoff() {
        let result = QuickActionResult(
            conversationID: UUID(), message: "Sure, I will add a lunch too!\n\nThis is taking a while.",
            continuation: .handoff, toolOutcomes: [outcome(attachments: [addedCard()])],
            continuationLine: "This is taking a while.")

        let report = CalendarEventSiri.report(for: result, filledExtras: false)

        #expect(report.event?.title == "Dentist")
        #expect(report.event?.calendarID == "default")
        #expect(report.line.contains("Dentist") && report.line.hasSuffix("This is taking a while."))
        #expect(!report.line.contains("lunch"), "\(report.line)")
        #expect(!report.line.contains("Nothing was added"), "More may still happen in the app")
    }

    @Test("a turn that hands off with nothing added says only IBuddy's line")
    func nothingAddedYet() {
        let result = QuickActionResult(
            conversationID: UUID(), message: "I added it for you!\n\nContinue in IBuddy.", continuation: .handoff,
            continuationLine: "Continue in IBuddy.")

        let report = CalendarEventSiri.report(for: result, filledExtras: false)

        #expect(report.event == nil)
        #expect(report.line == "Continue in IBuddy.")
    }

    @Test("a confirmation nobody answered adds nothing, and does not say the details were wrong")
    func dismissed() {
        let result = QuickActionResult(conversationID: UUID(), message: "Done!", toolOutcomes: [outcome()])

        let report = CalendarEventSiri.report(for: result, filledExtras: false)

        #expect(report.event == nil)
        #expect(!report.line.contains("details"), "\(report.line)")
    }
}
