internal import Foundation
public import IBuddyPluginSDK

/// Lists the events that overlap a date range.
struct ListEventsTool: AssistantTool {
    let name = "list_events"
    let description =
        "Lists the user's calendar events that overlap a date range, optionally in one calendar. "
        + "Dates are ISO 8601, for example 2026-12-11 or 2026-12-11T09:00. With no range it lists the rest of today. "
        + "Each event has an id, title, start, end, calendar, location, repeats and changeable."
    let parameters: JSONSchema = .object(
        properties: [
            "from": .string(description: "The start of the range. Defaults to now."),
            "to": .string(
                description:
                    "The end of the range, or the end of that day when it has no time. Defaults to the end of the "
                    + "'from' day. At most 93 days after 'from'."),
            "calendar": .string(
                description:
                    "Only events in the calendar with this name. Leave it out to search every calendar. "
                    + "Never invent a calendar name: pass one only when the user named it."),
        ])
    let effect = ToolEffect.read
    // Event titles and locations can be written by other people: invitations, shared calendars, imported files.
    let trust = OutputTrust.untrusted
    var progressTitle: String? { String(localized: "calendar.progress.list", bundle: .module) }

    let store: any CalendarStore
    let permissions: any PermissionsBroker

    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        if let denied = await permissions.requireAccess(to: .calendar) { return denied }
        let zone = context.timeZone
        let range: (Date, Date)
        do {
            range = try EventDates.range(
                from: arguments["from"]?.stringValue, to: arguments["to"]?.stringValue, now: context.date, in: zone)
        } catch let error as EventDates.RangeError {
            return .error(error.message)
        }
        return try await CalendarToolSupport.guarded {
            var calendarID: String?
            if let requested = arguments["calendar"]?.stringValue {
                let calendars = try await store.calendars()
                switch EventOutput.lookup(requested, among: calendars) {
                case .found(let calendar): calendarID = calendar.id
                case .unknown:
                    return EventOutput.calendarError(
                        "There is no calendar named '\(EventText.clean(requested))'.", naming: calendars)
                case .ambiguous(let matches):
                    return EventOutput.calendarError(
                        "More than one calendar is named '\(EventText.clean(requested))'. Ask the user which one.",
                        naming: matches)
                }
            }
            let all = EventOutput.sorted(
                try await store.events(from: range.0, to: range.1, calendarID: calendarID), in: zone)
            let shown = Array(all.prefix(EventOutput.listLimit))
            var answer: [String: JSONValue] = [
                "count": .number(Double(shown.count)),
                "events": .array(shown.map { EventOutput.json($0, in: zone) }),
            ]
            guard !shown.isEmpty else {
                answer["note"] = .string("There are no events in that range.")
                return ToolOutput(forModel: .object(answer))
            }
            let leftOut = all.count - shown.count
            if leftOut > 0 {
                answer["left_out"] = .number(Double(leftOut))
                answer["note"] = .string("\(leftOut) more events in the range are not shown. Ask for a shorter range.")
            }
            let heading = EventOutput.heading(
                from: range.0, to: range.1, now: context.date, locale: context.locale, zone: zone)
            return ToolOutput(
                forModel: .object(answer),
                attachments: [
                    EventOutput.card(
                        kind: "list", heading: heading, events: shown, range: range, leftOut: leftOut,
                        moreStart: all.dropFirst(shown.count).first?.start, now: context.date, in: zone)
                ])
        }
    }
}
