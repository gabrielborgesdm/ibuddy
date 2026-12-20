internal import Foundation

/// Reading and writing the dates the model talks about.
enum EventDates {
    /// A date the model gave: the moment, and whether it had a time.
    struct Parsed: Sendable, Hashable {
        let date: Date
        let hasTime: Bool
    }

    static let dateHelp = "Use ISO 8601, for example 2026-12-11 or 2026-12-11T09:00."
    static let maxRangeDays = 93

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// Reads an ISO 8601 date or date and time.
    ///
    /// A time with no offset is read in `zone`. A date with no time is the start of that day in `zone`.
    static func parse(_ text: String, in zone: TimeZone) -> Parsed? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let internet = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [
            [.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds],
        ] {
            internet.formatOptions = options
            if let date = internet.date(from: trimmed) { return Parsed(date: date, hasTime: true) }
        }
        for pattern in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            if let date = date(from: trimmed, pattern: pattern, in: zone) { return Parsed(date: date, hasTime: true) }
        }
        return date(from: trimmed, pattern: "yyyy-MM-dd", in: zone).map { Parsed(date: $0, hasTime: false) }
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

    /// A moment as the model reads it: ISO 8601 in the user's time zone, with the offset.
    static func iso(_ date: Date, in zone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone))
    }

    /// A day as the model reads it: `2026-12-11`.
    static func isoDay(_ date: Date, in zone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day())
    }

    static func startOfNextDay(after date: Date, in zone: TimeZone) -> Date {
        let calendar = calendar(zone)
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
    }

    /// Whether two moments fall on the same calendar day in `zone`.
    static func sameDay(_ lhs: Date, _ rhs: Date, in zone: TimeZone) -> Bool {
        calendar(zone).isDate(lhs, inSameDayAs: rhs)
    }

    // MARK: Ranges

    /// Why a range can't be read.
    enum RangeError: Error {
        case unreadable(String)
        case endNotAfterStart
        case tooLong

        var message: String {
            switch self {
            case .unreadable(let text): "Couldn't read the date '\(text)'. \(EventDates.dateHelp)"
            case .endNotAfterStart: "The end of the range must be after its start."
            case .tooLong: "The range is longer than \(EventDates.maxRangeDays) days. Ask for a shorter range."
            }
        }
    }

    /// The range to list.
    ///
    /// `from` defaults to now, and `to` to the end of the `from` day. A date-only `to` means
    /// the end of that day.
    static func range(from: String?, to: String?, now: Date, in zone: TimeZone) throws -> (Date, Date) {
        var start = now
        if let from {
            guard let parsed = parse(from, in: zone) else { throw RangeError.unreadable(from) }
            start = parsed.date
        }
        var end = startOfNextDay(after: start, in: zone)
        if let to {
            guard let parsed = parse(to, in: zone) else { throw RangeError.unreadable(to) }
            end = parsed.hasTime ? parsed.date : startOfNextDay(after: parsed.date, in: zone)
        }
        guard end > start else { throw RangeError.endNotAfterStart }
        guard end.timeIntervalSince(start) <= Double(maxRangeDays) * 86_400 else { throw RangeError.tooLong }
        return (start, end)
    }
}
