internal import Foundation
public import IBuddyPluginSDK

/// Adds an event, after the user confirms.
///
/// The tool is declared trusted and marks as untrusted every result that holds text read from the calendar:
/// the calendars to choose from, an overlapping event, the default calendar's title, and every error. A result
/// can only be made stricter than the tool's declared trust, so a tool declared untrusted could never leave the
/// turn trusted after a plain success.
struct AddEventTool: AssistantTool {
    let name = "add_event"
    let description =
        "Adds an event to the user's calendar. Give the start as ISO 8601 in the user's time zone, for example "
        + "2026-12-11T15:00, or just the day for an all-day event. With no end or length the event lasts one hour. "
        + "Leave out 'calendar' to use the default calendar. When the user asks to be reminded about this event, "
        + "use alerts_minutes_before (a day before is 1440). A standalone \"remind me to…\" that is not about an "
        + "event belongs to the Reminders tools."
    let parameters: JSONSchema = .object(
        properties: [
            "title": .string(description: "The event's title, for example \"Dentist\"."),
            "start": .string(description: "When it starts."),
            "end": .string(description: "When it ends. Leave out to use length_minutes or the default."),
            "length_minutes": .integer(description: "How long it lasts, when no end is given."),
            "calendar": .string(description: "The calendar to add it to. Leave it out for the default calendar."),
            "location": .string(description: "Where it happens."),
            "alerts_minutes_before": .array(
                items: .integer(), description: "Up to three alerts, each in minutes before the start."),
        ], required: ["title", "start"])
    let effect = ToolEffect.write
    let trust = OutputTrust.trusted
    var progressTitle: String? { String(localized: "calendar.progress.add", bundle: .module) }

    let store: any CalendarStore
    let permissions: any PermissionsBroker
    /// The default calendar when the turn began, if access was granted and there was one.
    let defaultCalendar: CalendarInfo?
    /// Called when the default calendar turns out to be missing or different, so the next turn reads it again.
    let defaultCalendarWasWrong: @Sendable () async -> Void

    func confirmationSummary(for arguments: JSONValue, context: ToolContext) -> String? {
        let title = arguments["title"]?.stringValue ?? ""
        let plan = try? EventPlanning.planAdd(arguments, in: context.timeZone)
        // A call that is refused later still names the time, place and alerts that can be read.
        let event = plan?.event ?? EventPlanning.readableAdd(arguments, in: context.timeZone)
        let calendarName: String?
        switch plan?.calendar ?? CalendarRequest(arguments["calendar"]?.stringValue) {
        case .defaultCalendar: calendarName = defaultCalendar?.name
        case .named(let name): calendarName = name
        }
        return EventText.add(
            event, title: plan?.event.title ?? title, calendarName: calendarName, locale: context.locale,
            zone: context.timeZone)
    }

    /// A refusal when the user didn't confirm `current` as the default calendar, or `nil` when they did.
    ///
    /// The confirmation may not have named the default calendar although it could have, or it may have named
    /// another one. The next confirmation names it. On first use, before access was granted, it can't name the
    /// calendar, and approving it allows the default.
    private func refusalForDefault(_ current: CalendarInfo, hadAccess: Bool) async -> ToolOutput? {
        guard let expected = defaultCalendar else {
            // On first use the confirmation couldn't read the calendar yet, and the user allowed it by approving.
            if !hadAccess { return nil }
            await defaultCalendarWasWrong()
            return .error("The confirmation didn't name the default calendar, so nothing was added. Ask again.")
        }
        guard expected.id == current.id else {
            await defaultCalendarWasWrong()
            return .error("The default calendar changed after the user confirmed, so nothing was added. Ask again.")
        }
        return nil
    }

    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        let hadAccess = await permissions.status(of: .calendar) == .granted
        if let denied = await permissions.requireAccess(to: .calendar) { return denied }
        let zone = context.timeZone
        let plan: AddPlan
        do {
            plan = try EventPlanning.planAdd(arguments, in: zone)
        } catch let error as PlanError {
            return .error(error.message)
        }
        return try await CalendarToolSupport.guarded {
            let calendars = try await store.calendars()
            let writable = calendars.filter(\.canTakeEvents)
            let target: CalendarInfo
            switch plan.calendar {
            case .defaultCalendar:
                guard let current = try await store.defaultCalendar() else {
                    await defaultCalendarWasWrong()
                    return EventOutput.calendarError(
                        "There is no default calendar for new events. Ask the user which calendar to use.",
                        naming: writable)
                }
                if let refusal = await refusalForDefault(current, hadAccess: hadAccess) { return refusal }
                target = current
            case .named(let requested):
                switch EventOutput.lookup(requested, among: calendars) {
                case .found(let calendar) where calendar.canTakeEvents: target = calendar
                case .found:
                    return EventOutput.calendarError(
                        "The calendar '\(requested)' can't take events.", naming: writable)
                case .unknown:
                    return EventOutput.calendarError("There is no calendar named '\(requested)'.", naming: writable)
                case .ambiguous(let matches):
                    return EventOutput.calendarError(
                        "More than one calendar is named '\(requested)'. Ask the user which one.", naming: matches)
                }
            }
            let overlapping = EventOutput.sorted(
                try await store.events(from: plan.event.start, to: plan.event.end, calendarID: nil), in: zone)
            let created = try await store.add(plan.event, calendarID: target.id)
            return result(plan: plan, created: created, target: target, overlapping: overlapping, context: context)
        }
    }

    /// What the model reads after an event was added.
    ///
    /// It describes the event as the model gave it, and names the calendar as the model wrote it, or as "the
    /// default calendar" without its title, so it is trusted. When it names an overlapping event it is not.
    private func result(
        plan: AddPlan, created: EventItem, target: CalendarInfo, overlapping: [EventItem], context: ToolContext
    ) -> ToolOutput {
        let zone = context.timeZone
        var event: [String: JSONValue] = [
            "title": .string(plan.event.title), "calendar": .string(Self.calendarLabel(plan.calendar)),
            "alerts_minutes_before": .array(plan.event.alertsMinutesBefore.map { .number(Double($0)) }),
        ]
        if plan.event.allDay {
            event["start"] = .string(EventDates.isoDay(plan.event.start, in: zone))
            event["all_day"] = .bool(true)
        } else {
            event["start"] = .string(EventDates.iso(plan.event.start, in: zone))
            event["end"] = .string(EventDates.iso(plan.event.end, in: zone))
        }
        if case .set(let location) = plan.event.location { event["location"] = .string(location) }
        var answer: [String: JSONValue] = ["created": .bool(true), "event": .object(event)]
        var output = ToolOutput(forModel: .object([:]))
        if !overlapping.isEmpty {
            answer["overlaps"] = .array(overlapping.map(Self.overlap(zone: zone)))
            answer["note"] = .string("The new event overlaps the events listed. Tell the user.")
            output.trust = .untrusted
        }
        output.forModel = .object(answer)
        output.attachments = [
            EventOutput.card(
                kind: "added", heading: String(localized: "calendar.card.added", bundle: .module), events: [created],
                calendarID: plan.calendar == .defaultCalendar ? CalendarPlugin.defaultCalendarID : target.id,
                now: context.date, in: zone)
        ]
        return output
    }

    private static func calendarLabel(_ request: CalendarRequest) -> String {
        switch request {
        case .defaultCalendar: String(localized: "calendar.calendar.default", bundle: .module)
        case .named(let name): name
        }
    }

    /// An overlapping event, as a listing names it: title and time only, never its location.
    private static func overlap(zone: TimeZone) -> (EventItem) -> JSONValue {
        { item in
            var row: [String: JSONValue] = ["title": .string(item.title)]
            if item.allDay {
                row["start"] = .string(EventDates.isoDay(item.start, in: zone))
                row["all_day"] = .bool(true)
            } else {
                row["start"] = .string(EventDates.iso(item.start, in: zone))
                row["end"] = .string(EventDates.iso(item.end, in: zone))
            }
            return .object(row)
        }
    }
}
