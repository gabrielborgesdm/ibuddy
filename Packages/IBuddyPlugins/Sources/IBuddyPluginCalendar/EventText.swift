internal import Foundation

/// Cleaning the text the model gives, and the sentences a confirmation says.
enum EventText {
    static let titleLimit = 200
    static let locationLimit = 300

    // MARK: Cleaning

    /// `text` without hidden or direction-changing characters, line breaks or control characters.
    ///
    /// Format characters (category Cf: bidi overrides and isolates, zero-width characters) are removed. Every
    /// newline, including U+2028 and U+2029, and every other control character becomes a space, and runs of
    /// spaces collapse.
    static func clean(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .format: continue
            case .control, .lineSeparator, .paragraphSeparator: scalars.append(" ")
            default: scalars.append(scalar)
            }
        }
        return String(scalars).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// `text` cleaned and wrapped in a first-strong isolate, so right-to-left text can't reorder what is around it.
    static func isolated(_ text: String) -> String {
        "\u{2068}" + clean(text) + "\u{2069}"
    }

    /// Whether two pieces of text are the same once cleaned, ignoring case.
    static func same(_ lhs: String, _ rhs: String) -> Bool {
        clean(lhs).compare(clean(rhs), options: .caseInsensitive) == .orderedSame
    }

    // MARK: Pieces of a sentence

    private static func template(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: .module)
    }

    private static func fill(_ key: String.LocalizationValue, _ arguments: any CVarArg..., locale: Locale) -> String {
        String(format: template(key), locale: locale, arguments: arguments)
    }

    /// Spaces that never break, which a spoken sentence doesn't need, become ordinary spaces.
    static func plainSpaces(_ text: String) -> String {
        var result = text
        for space in ["\u{202F}", "\u{2009}", "\u{00A0}", "\u{2007}"] {
            result = result.replacingOccurrences(of: space, with: " ")
        }
        return result
    }

    static func day(_ date: Date, locale: Locale, zone: TimeZone) -> String {
        plainSpaces(date.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: locale, timeZone: zone)))
    }

    static func time(_ date: Date, locale: Locale, zone: TimeZone) -> String {
        plainSpaces(date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone)))
    }

    /// "3:00 to 4:00 PM", with words instead of a dash, because Siri speaks it.
    static func interval(_ start: Date, _ end: Date, locale: Locale, zone: TimeZone) -> String {
        let style = Date.IntervalFormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone)
        let joined = plainSpaces(style.format(start..<end))
        let dash = joined.range(of: "\\s*[\\u2013\\u2014-]\\s*", options: .regularExpression)
        guard let dash else { return joined }
        return joined.replacingCharacters(in: dash, with: " " + template("calendar.to") + " ")
    }

    /// "Friday, December 26, 2026 at 3:00 PM", or "Friday, December 26, 2026 (all day)".
    static func moment(_ date: Date, hasTime: Bool, locale: Locale, zone: TimeZone) -> String {
        let dayText = day(date, locale: locale, zone: zone)
        if hasTime {
            return fill("calendar.moment.timed", dayText, time(date, locale: locale, zone: zone), locale: locale)
        }
        return fill("calendar.moment.allDay", dayText, locale: locale)
    }

    /// When an event happens, with its own preposition: "on Friday, December 26, 2026, from 3:00 to 4:00 PM".
    static func when(_ event: PlannedEvent, locale: Locale, zone: TimeZone) -> String {
        if event.allDay {
            let lastDay = EventDates.calendar(zone).date(byAdding: .day, value: -1, to: event.end) ?? event.end
            if EventDates.sameDay(event.start, lastDay, in: zone) || lastDay < event.start {
                return fill("calendar.when.allDay", day(event.start, locale: locale, zone: zone), locale: locale)
            }
            return fill(
                "calendar.when.allDayRange", day(event.start, locale: locale, zone: zone),
                day(lastDay, locale: locale, zone: zone), locale: locale)
        }
        if EventDates.sameDay(event.start, event.end, in: zone) {
            return fill(
                "calendar.when.timed", day(event.start, locale: locale, zone: zone),
                interval(event.start, event.end, locale: locale, zone: zone), locale: locale)
        }
        return fill(
            "calendar.when.timedRange", moment(event.start, hasTime: true, locale: locale, zone: zone),
            moment(event.end, hasTime: true, locale: locale, zone: zone), locale: locale)
    }

    static var unreadableTime: String { template("calendar.when.unreadable") }

    /// "1 day before", or "when it starts".
    static func alert(minutes: Int, locale: Locale) -> String {
        guard minutes > 0 else { return template("calendar.alert.atStart") }
        let duration = Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.weeks, .days, .hours, .minutes], width: .wide).locale(locale))
        return fill("calendar.alert.before", duration, locale: locale)
    }

    static func alerts(_ minutes: [Int], locale: Locale) -> String {
        minutes.map { alert(minutes: $0, locale: locale) }.formatted(.list(type: .and).locale(locale))
    }

    /// "the Home calendar", or "the default calendar" when `name` is `nil`.
    static func calendarPhrase(_ name: String?, locale: Locale) -> String {
        guard let name else { return template("calendar.calendar.default") }
        return fill("calendar.calendar.named", isolated(name), locale: locale)
    }

    // MARK: Confirmations

    /// The confirmation for adding an event.
    ///
    /// - Parameters:
    ///   - event: What will be written, or `nil` when the start couldn't be read.
    ///   - title: The event's title.
    ///   - calendarName: The calendar by name, or `nil` for "the default calendar".
    ///   - locale: The language and format of dates.
    ///   - zone: The time zone the times are read in.
    /// - Returns: The sentence the user approves.
    static func add(
        _ event: PlannedEvent?, title: String, calendarName: String?, locale: Locale, zone: TimeZone
    ) -> String {
        let place = calendarPhrase(calendarName, locale: locale)
        let when = event.map { when($0, locale: locale, zone: zone) } ?? unreadableTime
        var sentence = fill("calendar.summary.add", isolated(title), place, when, locale: locale)
        if let event {
            if case .set(let location) = event.location {
                sentence += fill("calendar.summary.at", isolated(location), locale: locale)
            }
            if !event.alertsMinutesBefore.isEmpty {
                let key: String.LocalizationValue =
                    event.alertsMinutesBefore.count == 1 ? "calendar.summary.alert" : "calendar.summary.alerts"
                sentence += fill(key, alerts(event.alertsMinutesBefore, locale: locale), locale: locale)
            }
        }
        return sentence + "?"
    }

    /// The confirmation for changing an event: the event it names, and every change.
    static func change(  // swiftlint:disable:this function_body_length
        identity: EventIdentity, changes: EventChanges, locale: Locale, zone: TimeZone
    ) -> String {
        let named = fill(
            "calendar.summary.change", isolated(identity.title),
            identity.start.map { moment($0.date, hasTime: $0.hasTime, locale: locale, zone: zone) } ?? unreadableTime,
            calendarPhrase(identity.calendar, locale: locale), locale: locale)
        var clauses: [String] = []
        if let title = changes.newTitle {
            clauses.append(fill("calendar.change.rename", isolated(title), locale: locale))
        }
        if changes.newStartText != nil {
            if let start = changes.newStart {
                clauses.append(
                    start.hasTime
                        ? fill(
                            "calendar.change.move", moment(start.date, hasTime: true, locale: locale, zone: zone),
                            locale: locale)
                        : fill("calendar.change.allDay", day(start.date, locale: locale, zone: zone), locale: locale))
            } else {
                clauses.append(template("calendar.change.moveUnreadable"))
            }
        }
        if changes.newEndText != nil {
            if let end = changes.newEnd {
                clauses.append(
                    fill(
                        "calendar.change.end", moment(end.date, hasTime: end.hasTime, locale: locale, zone: zone),
                        locale: locale))
            } else {
                clauses.append(template("calendar.change.endUnreadable"))
            }
        }
        if let minutes = changes.newLengthMinutes {
            let length = Duration.seconds(minutes * 60).formatted(
                .units(allowed: [.days, .hours, .minutes], width: .wide).locale(locale))
            clauses.append(fill("calendar.change.length", length, locale: locale))
        }
        if let location = changes.newLocation {
            let key: String.LocalizationValue =
                location.isEmpty ? "calendar.change.removeLocation" : "calendar.change.location"
            clauses.append(location.isEmpty ? template(key) : fill(key, isolated(location), locale: locale))
        }
        if let alerts = changes.newAlertsMinutesBefore {
            clauses.append(
                alerts.isEmpty
                    ? template("calendar.change.removeAlerts")
                    : fill("calendar.change.alerts", self.alerts(alerts, locale: locale), locale: locale))
        }
        var sentence: String
        if clauses.isEmpty {
            sentence = named + "? " + template("calendar.change.nothing")
        } else {
            sentence = named + ": " + clauses.formatted(.list(type: .and).locale(locale)) + "?"
        }
        if identity.repeats { sentence += " " + template("calendar.change.repeats") }
        return sentence
    }

    /// The confirmation for deleting an event.
    static func delete(identity: EventIdentity, locale: Locale, zone: TimeZone) -> String {
        var sentence = fill(
            "calendar.summary.delete", isolated(identity.title),
            identity.start.map { moment($0.date, hasTime: $0.hasTime, locale: locale, zone: zone) } ?? unreadableTime,
            calendarPhrase(identity.calendar, locale: locale), locale: locale)
        if identity.repeats { sentence += " " + template("calendar.delete.repeats") }
        return sentence
    }
}
