internal import Foundation
internal import IBuddyPluginSDK

/// Reading and writing the dates and lists the model talks about.
enum ReminderFormatting {
    /// A date the model gave that couldn't be read.
    struct UnreadableDate: Error {
        let text: String
    }

    static let dateHelp = "Use ISO 8601, for example 2026-12-11 or 2026-12-11T09:00."

    // MARK: Dates

    /// Reads an ISO 8601 date or date and time.
    ///
    /// A time with no offset is read in `zone`. A date with no time is the start of that day in `zone`.
    static func parse(_ text: String, in zone: TimeZone) -> ReminderDue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let internet = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [
            [.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds],
        ] {
            internet.formatOptions = options
            if let date = internet.date(from: trimmed) { return ReminderDue(date: date, hasTime: true) }
        }
        for pattern in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            if let date = date(from: trimmed, pattern: pattern, in: zone) {
                return ReminderDue(date: date, hasTime: true)
            }
        }
        return date(from: trimmed, pattern: "yyyy-MM-dd", in: zone).map { ReminderDue(date: $0, hasTime: false) }
    }

    private static func date(from text: String, pattern: String, in zone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.isLenient = false
        formatter.dateFormat = pattern
        return formatter.date(from: text)
    }

    /// The start of a range: the moment given, or the start of the day.
    static func lowerBound(_ text: String?, in zone: TimeZone) throws -> Date? {
        guard let text else { return nil }
        guard let due = parse(text, in: zone) else { throw UnreadableDate(text: text) }
        return due.date
    }

    /// The end of a range, exclusive: the moment given, or the start of the day after a day.
    static func upperBound(_ text: String?, in zone: TimeZone) throws -> Date? {
        guard let text else { return nil }
        guard let due = parse(text, in: zone) else { throw UnreadableDate(text: text) }
        guard !due.hasTime else { return due.date }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(byAdding: .day, value: 1, to: due.date)
    }

    /// A due date as the model reads it: ISO 8601 in the user's time zone.
    static func iso(_ due: ReminderDue, in zone: TimeZone) -> String {
        if due.hasTime {
            return due.date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone))
        }
        return due.date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day())
    }

    /// A due date as a person says it: "Friday, December 11, 2026 at 9:00 AM".
    static func spoken(_ due: ReminderDue, context: ToolContext) -> String {
        due.date.formatted(
            Date.FormatStyle(
                date: .complete, time: due.hasTime ? .shortened : .omitted, locale: context.locale,
                timeZone: context.timeZone))
    }

    // MARK: Lists

    /// The list whose name matches `requested`, ignoring case and accents.
    static func list(named requested: String, among names: [String]) -> String? {
        let wanted = fold(requested)
        return names.first { fold($0) == wanted }
    }

    private static func fold(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The error for a list that doesn't exist, naming the lists that do.
    ///
    /// Untrusted whichever tool returns it: shared lists are named by other people.
    static func unknownList(_ requested: String, available: [String]) -> ToolOutput {
        var output = ToolOutput.error(
            "There is no list named '\(requested)'. Available lists: \(available.joined(separator: ", ")).")
        output.trust = .untrusted
        return output
    }

    // MARK: What the model and the card read

    /// One reminder as JSON.
    static func json(_ item: ReminderItem, in zone: TimeZone) -> JSONValue {
        var row: [String: JSONValue] = [
            "title": .string(item.title), "list": .string(item.listName), "priority": .string(item.priority.rawValue),
        ]
        if let due = item.due {
            row["due"] = .string(iso(due, in: zone))
            if !due.hasTime { row["all_day"] = .bool(true) }
        }
        return .object(row)
    }

    /// A card that lists `reminders`.
    static func card(_ heading: String, _ reminders: [ReminderItem], in zone: TimeZone) -> Attachment {
        Attachment(
            kind: ReminderCardKind.name, title: heading,
            summary: String(localized: "reminders.card.count \(reminders.count)", bundle: .module),
            payload: .object(["reminders": .array(reminders.map { json($0, in: zone) })]))
    }

    /// Titles first by due date (undated last), then alphabetically.
    static func sorted(_ reminders: [ReminderItem]) -> [ReminderItem] {
        reminders.sorted {
            switch ($0.due?.date, $1.due?.date) {
            case (let lhs?, let rhs?) where lhs != rhs: lhs < rhs
            case (_?, nil): true
            case (nil, _?): false
            default: $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }
}

/// The attachment kind of the reminders card.
enum ReminderCardKind {
    static let name = "reminders.card"
}
