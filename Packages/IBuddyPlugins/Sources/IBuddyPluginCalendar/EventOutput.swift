internal import Foundation
internal import IBuddyPluginSDK

/// The attachment kind of the calendar card.
enum CalendarCardKind {
    static let name = "calendar.card"
}

/// What the model and the card read.
enum EventOutput {
    static let listLimit = 50

    // MARK: Events as JSON

    /// One event as the model reads it: ISO 8601 in the user's time zone, all-day events with a date only.
    ///
    /// An all-day event's `end` is its last day.
    static func json(_ item: EventItem, in zone: TimeZone, withAlerts: Bool = false) -> JSONValue {
        var row: [String: JSONValue] = [
            "id": .string(item.id), "title": .string(item.title), "calendar": .string(item.calendar),
            "repeats": .bool(item.repeats), "changeable": .bool(item.changeable),
        ]
        if item.allDay {
            row["start"] = .string(EventDates.isoDay(item.start, in: zone))
            let lastDay = EventDates.calendar(zone).date(byAdding: .day, value: -1, to: item.end) ?? item.end
            row["end"] = .string(EventDates.isoDay(max(lastDay, item.start), in: zone))
            row["all_day"] = .bool(true)
        } else {
            row["start"] = .string(EventDates.iso(item.start, in: zone))
            row["end"] = .string(EventDates.iso(item.end, in: zone))
        }
        if let location = item.location { row["location"] = .string(location) }
        if item.isUnansweredInvitation { row["unanswered_invitation"] = .bool(true) }
        if withAlerts { row["alerts_minutes_before"] = .array(item.alertsMinutesBefore.map { .number(Double($0)) }) }
        return .object(row)
    }

    /// The events sorted by start, all-day events first on their day, then by title.
    static func sorted(_ items: [EventItem], in zone: TimeZone) -> [EventItem] {
        items.sorted {
            let (lhsDay, rhsDay) = (
                EventDates.calendar(zone).startOfDay(for: $0.start), EventDates.calendar(zone).startOfDay(for: $1.start)
            )
            if lhsDay != rhsDay { return lhsDay < rhsDay }
            if $0.allDay != $1.allDay { return $0.allDay }
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    // MARK: Calendar names

    /// The result of looking a calendar up by the name the model gave.
    enum Lookup {
        case found(CalendarInfo)
        case unknown
        case ambiguous([CalendarInfo])
    }

    /// The calendar `requested` names: its display name ignoring case and accents, or its name without an account
    /// when that is unambiguous.
    ///
    /// A bare name that matches two calendars is ambiguous.
    static func lookup(_ requested: String, among calendars: [CalendarInfo]) -> Lookup {
        let wanted = CalendarMapping.fold(EventText.clean(requested))
        if let exact = calendars.first(where: { CalendarMapping.fold($0.name) == wanted }) { return .found(exact) }
        guard !CalendarMapping.isDefaultWord(wanted) else { return .unknown }
        let sameBase = calendars.filter { CalendarMapping.fold($0.baseName) == wanted }
        switch sameBase.count {
        case 0: return .unknown
        case 1: return .found(sameBase[0])
        default: return .ambiguous(sameBase)
        }
    }

    /// The error for a calendar that can't be used, naming the calendars that can.
    ///
    /// Untrusted: calendars are named by whoever owns or shares them.
    static func calendarError(_ message: String, naming calendars: [CalendarInfo]) -> ToolOutput {
        let names = calendars.map { "'\(EventText.clean($0.name))'" }.joined(separator: ", ")
        var output = ToolOutput.error(names.isEmpty ? message : "\(message) Calendars: \(names).")
        output.trust = .untrusted
        return output
    }

    // MARK: Cards

    /// A card for events. `kind` is `list`, `added` or `changed`.
    ///
    /// - Parameters:
    ///   - kind: `list`, `added` or `changed`.
    ///   - heading: The card's title.
    ///   - events: The events to show.
    ///   - range: The days the card covers, for a list.
    ///   - leftOut: How many events did not fit.
    ///   - moreStart: Where the events left out begin.
    ///   - calendarID: For an added event, its calendar's identifier, or `"default"` when the default
    ///     calendar was used, so a Shortcut can pass it back to "Create Event". Never shown on the card.
    ///   - now: The time the card is made.
    ///   - zone: The time zone the days are read in.
    /// - Returns: The card as an attachment.
    static func card(
        kind: String, heading: String, events: [EventItem], range: (Date, Date)? = nil, leftOut: Int = 0,
        moreStart: Date? = nil, calendarID: String? = nil, now: Date, in zone: TimeZone
    ) -> Attachment {
        var payload: [String: JSONValue] = [
            "kind": .string(kind), "as_of": .number(now.timeIntervalSince1970),
            "events": .array(
                events.map { event in
                    let row = cardRow(event, withAlerts: kind != "list", in: zone)
                    guard let calendarID, case .object(var fields) = row else { return row }
                    fields["calendar_id"] = .string(calendarID)
                    return .object(fields)
                }),
        ]
        if let range {
            payload["range_start"] = .number(range.0.timeIntervalSince1970)
            payload["range_end"] = .number(range.1.timeIntervalSince1970)
        }
        if leftOut > 0 {
            payload["left_out"] = .number(Double(leftOut))
            if let moreStart { payload["more_start"] = .number(moreStart.timeIntervalSince1970) }
        }
        return Attachment(
            kind: CalendarCardKind.name, title: heading,
            summary: String(localized: "calendar.card.count \(events.count)", bundle: .module),
            payload: .object(payload))
    }

    /// One event in a card: what the model reads, and the moments as seconds since 1970, so the card shows them
    /// in the device's time zone and clock without reading text.
    static func cardRow(_ item: EventItem, withAlerts: Bool, in zone: TimeZone) -> JSONValue {
        guard case .object(var row) = json(item, in: zone, withAlerts: withAlerts) else { return .null }
        row["start_at"] = .number(item.start.timeIntervalSince1970)
        row["end_at"] = .number(item.end.timeIntervalSince1970)
        return .object(row)
    }

    /// The heading of a listing: "Today", "Tomorrow", the day, or the range.
    static func heading(from start: Date, to end: Date, now: Date, locale: Locale, zone: TimeZone) -> String {
        let calendar = EventDates.calendar(zone)
        let lastDay = calendar.date(byAdding: .second, value: -1, to: end) ?? end
        if calendar.isDate(start, inSameDayAs: lastDay) || end.timeIntervalSince(start) <= 86_400 {
            return dayName(start, now: now, locale: locale, zone: zone)
        }
        let range = (calendar.startOfDay(for: start)..<calendar.startOfDay(for: lastDay).addingTimeInterval(1))
        return EventText.plainSpaces(
            range.formatted(
                Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: zone)))
    }

    /// "Today", "Tomorrow", or "Mon, Dec 22".
    static func dayName(_ date: Date, now: Date, locale: Locale, zone: TimeZone) -> String {
        let calendar = EventDates.calendar(zone)
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "calendar.day.today", bundle: .module) }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow)
        {
            return String(localized: "calendar.day.tomorrow", bundle: .module)
        }
        return EventText.plainSpaces(
            date.formatted(
                Date.FormatStyle(locale: locale, timeZone: zone).weekday(.abbreviated).month(.abbreviated).day()))
    }
}
