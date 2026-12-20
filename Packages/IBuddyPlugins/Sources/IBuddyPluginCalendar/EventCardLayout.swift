internal import Foundation
internal import IBuddyPluginSDK

nonisolated extension EventCard {
    /// The rows, headers, labels and URLs for a card's payload.
    ///
    /// All of it is pure: the payload, the locale and the time zone decide it. Titles and locations are plain
    /// text, never markup, so an event title can't render a link.
    static func layout(  // swiftlint:disable:this function_body_length
        of payload: JSONValue, locale: Locale, timeZone zone: TimeZone
    ) -> Layout {
        let calendar = EventDates.calendar(zone)
        let events = payload["events"]?.arrayValue ?? []
        let asOf = payload["as_of"]?.numberValue.map { Date(timeIntervalSince1970: $0) } ?? Date()
        let rangeStart = payload["range_start"]?.numberValue.map { Date(timeIntervalSince1970: $0) }
        let rangeEnd = payload["range_end"]?.numberValue.map { Date(timeIntervalSince1970: $0) }
        let groupsByDay: Bool
        if let rangeStart, let rangeEnd {
            let lastDay = calendar.date(byAdding: .second, value: -1, to: rangeEnd) ?? rangeEnd
            groupsByDay =
                !calendar.isDate(rangeStart, inSameDayAs: lastDay) && rangeEnd.timeIntervalSince(rangeStart) > 86_400
        } else {
            groupsByDay = false
        }

        struct Entry {
            let day: Date
            let order: Int
            let row: Row
        }
        var entries: [Entry] = []
        for (index, event) in events.enumerated() {
            guard let start = event["start_at"]?.numberValue.map({ Date(timeIntervalSince1970: $0) }),
                let end = event["end_at"]?.numberValue.map({ Date(timeIntervalSince1970: $0) })
            else { continue }
            let allDay = event["all_day"]?.boolValue == true
            // An event that began before the range sits under the first day of the range it covers.
            let day = calendar.startOfDay(for: rangeStart.map { max(start, $0) } ?? start)
            let time = timeText(start: start, end: end, allDay: allDay, on: day, locale: locale, zone: zone)
            let title = event["title"]?.stringValue ?? ""
            let calendarName = event["calendar"]?.stringValue ?? ""
            let location = event["location"]?.stringValue
            let repeats = event["repeats"]?.boolValue == true
            let alerts = (event["alerts_minutes_before"]?.arrayValue ?? []).compactMap {
                $0.numberValue.map { Int($0) }
            }
            let alertsText = alerts.isEmpty ? nil : EventText.alerts(alerts, locale: locale)
            let dayName = groupsByDay ? EventOutput.dayName(day, now: asOf, locale: locale, zone: zone) : nil
            let spokenTime = spoken(start: start, end: end, allDay: allDay, on: day, locale: locale, zone: zone)
            var parts = [title]
            if let dayName { parts.append(dayName) }
            parts.append(spokenTime)
            if !calendarName.isEmpty { parts.append(calendarName) }
            if let location { parts.append(location) }
            if repeats { parts.append(String(localized: "calendar.card.repeats", bundle: .module)) }
            if let alertsText { parts.append(alertsText) }
            entries.append(
                Entry(
                    day: day, order: index,
                    row: Row(
                        id: index, title: title,
                        subtitle: ([calendarName] + (location.map { [$0] } ?? [])).filter { !$0.isEmpty }.joined(
                            separator: " · "),
                        time: time, repeats: repeats, alerts: alertsText, url: calendarURL(on: start),
                        spokenLabel: parts.joined(separator: ", "))))
        }
        var sections: [Section] = []
        if groupsByDay {
            for day in Set(entries.map(\.day)).sorted() {
                let rows = entries.filter { $0.day == day }.sorted { $0.order < $1.order }.map(\.row)
                sections.append(
                    Section(
                        id: sections.count,
                        header: EventOutput.dayName(day, now: asOf, locale: locale, zone: zone), rows: rows))
            }
        } else {
            sections = [Section(id: 0, header: nil, rows: entries.map(\.row))]
        }
        let leftOut = payload["left_out"]?.numberValue.map { Int($0) } ?? 0
        let more = payload["more_start"]?.numberValue.map { Date(timeIntervalSince1970: $0) }
        return Layout(
            sections: sections, rowCount: entries.count, leftOut: leftOut, moreURL: more.flatMap(calendarURL(on:)))
    }

    /// "3:00 – 4:00 PM", "All day", "Until 5:00 PM" or "Until Sat".
    private static func timeText(  // swiftlint:disable:this function_parameter_count
        start: Date, end: Date, allDay: Bool, on day: Date, locale: Locale, zone: TimeZone
    ) -> String {
        let calendar = EventDates.calendar(zone)
        if allDay {
            let lastDay = calendar.date(byAdding: .day, value: -1, to: end) ?? end
            guard lastDay > day, !calendar.isDate(lastDay, inSameDayAs: day) else {
                return String(localized: "calendar.card.allDay", bundle: .module)
            }
            return until(weekday: lastDay, locale: locale, zone: zone)
        }
        if start < day {
            if calendar.isDate(end, inSameDayAs: day) {
                let clock = EventText.time(end, locale: locale, zone: zone)
                return String(format: String(localized: "calendar.card.untilTime", bundle: .module), clock)
            }
            return until(weekday: end, locale: locale, zone: zone)
        }
        if !calendar.isDate(end, inSameDayAs: start) {
            let clock = EventText.time(start, locale: locale, zone: zone)
            return String(format: String(localized: "calendar.card.fromTime", bundle: .module), clock)
        }
        let style = Date.IntervalFormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone)
        return EventText.plainSpaces(style.format(start..<end))
    }

    private static func until(weekday date: Date, locale: Locale, zone: TimeZone) -> String {
        let name = date.formatted(Date.FormatStyle(locale: locale, timeZone: zone).weekday(.abbreviated))
        return String(format: String(localized: "calendar.card.untilDay", bundle: .module), name)
    }

    /// The time as VoiceOver says it: words instead of a dash.
    private static func spoken(  // swiftlint:disable:this function_parameter_count
        start: Date, end: Date, allDay: Bool, on day: Date, locale: Locale, zone: TimeZone
    ) -> String {
        let calendar = EventDates.calendar(zone)
        if allDay || start < day || !calendar.isDate(end, inSameDayAs: start) {
            return timeText(start: start, end: end, allDay: allDay, on: day, locale: locale, zone: zone)
        }
        return EventText.interval(start, end, locale: locale, zone: zone)
    }
}
