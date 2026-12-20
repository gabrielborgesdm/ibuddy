import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginCalendar

/// What Siri parsed from "Create an event in IBuddy: …", reduced to what IBuddy uses.
///
/// Siri's parse is the user's own message, but the same intent is a "Create Event" action in Shortcuts, where
/// an automation can fill the title or location from text someone else wrote. Every text field is therefore
/// handled as text that may carry instructions.
struct SiriEventFields: Sendable, Hashable {
    var title: String
    var start: Date
    var end: Date?
    var allDay: Bool
    var location: String?
    /// The name of the calendar when it isn't the default, as the plugin names it, or `nil`.
    var calendarName: String?
    /// Whether Siri also filled a repeat rule, invitees or a note, which IBuddy doesn't add.
    var filledExtras: Bool
}

/// The prompt and the spoken lines of the calendar schema intent.
///
/// Pure, so tests call them directly.
enum CalendarEventSiri {
    /// The one tool the turn may use.
    static let addEvent = ToolID(pluginID: CalendarPlugin.manifest.id, toolName: "add_event")

    // MARK: Prompt

    /// The prompt for a turn that adds `fields` to the calendar.
    ///
    /// The ISO 8601 times with their offset sit beside the readable ones, so the model never has to read a
    /// localized date. Dates are formatted in `locale`, which is `Locale.current` outside tests.
    static func prompt(_ fields: SiriEventFields, locale: Locale = .current, zone: TimeZone = .current) -> String {
        let title = quoted(fields.title, limit: CalendarPlugin.titleLimit)
        var prompt = "Add \u{201C}\(title)\u{201D} to my calendar "
        let end = fields.end.flatMap { $0 > fields.start ? $0 : nil }
        if fields.allDay {
            let day = readableDay(fields.start, locale: locale, zone: zone)
            let isoStart = isoDay(fields.start, zone: zone)
            if let end, !Calendar(identifier: .gregorian).withZone(zone).isDate(end, inSameDayAs: fields.start) {
                prompt += "from \(day) to \(readableDay(end, locale: locale, zone: zone)), all day"
                prompt += " (\(isoStart) to \(isoDay(end, zone: zone)))"
            } else {
                prompt += "on \(day), all day (\(isoStart))"
            }
        } else {
            let day = readableDay(fields.start, locale: locale, zone: zone)
            let from = clock(fields.start, locale: locale, zone: zone)
            if let end {
                prompt += "on \(day) from \(from) to \(clock(end, locale: locale, zone: zone))"
                prompt += " (\(iso(fields.start, zone: zone)) to \(iso(end, zone: zone)))"
            } else {
                prompt += "on \(day) at \(from) (\(iso(fields.start, zone: zone)))"
            }
        }
        if let location = fields.location.map({ quoted($0, limit: CalendarPlugin.locationLimit) }), !location.isEmpty {
            prompt += ", at \u{201C}\(location)\u{201D}"
        }
        if let calendar = fields.calendarName.map({ quoted($0, limit: CalendarPlugin.titleLimit) }), !calendar.isEmpty {
            prompt += ", in my \u{201C}\(calendar)\u{201D} calendar"
        }
        return prompt + "."
    }

    /// `text` made safe for a prompt: cleaned, capped, and without any double quote mark, so a value can't close
    /// its own quotes.
    static func quoted(_ text: String, limit: Int) -> String {
        let cleaned = CalendarPlugin.sanitized(text, limit: limit)
        return cleaned.filter { !"\"\u{201C}\u{201D}".contains($0) }
    }

    private static func readableDay(_ date: Date, locale: Locale, zone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: locale, timeZone: zone))
    }

    private static func clock(_ date: Date, locale: Locale, zone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone))
    }

    private static func iso(_ date: Date, zone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone))
    }

    private static func isoDay(_ date: Date, zone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day())
    }

    // MARK: What Siri says

    /// What Siri is told, from what actually happened.
    ///
    /// The model's own words are never used.
    struct Report: Sendable, Hashable {
        /// The event that was added, when exactly one or more were.
        let event: AddedEvent?
        /// The line Siri says, and Shortcuts outputs.
        let line: String
    }

    /// The report for a finished turn.
    ///
    /// - An added event: the first one, and a line built here from the event IBuddy saved.
    /// - Nothing added: no event, and "Nothing was added to your calendar."
    /// - A turn that goes on in the app: what was added so far, then IBuddy's own line about the app. Not
    ///   "nothing was added", because the rest may still happen there, and never the model's words.
    static func report(
        for result: QuickActionResult, filledExtras: Bool, locale: Locale = .current, zone: TimeZone = .current
    ) -> Report {
        let outcomes = result.toolOutcomes
        let added = outcomes.filter { $0.toolID == addEvent && !$0.failed }
            .compactMap { outcome in outcome.attachments.compactMap(CalendarPlugin.addedEvent(in:)).first }
        let addFailed = outcomes.contains { $0.toolID == addEvent && $0.failed }
        let otherChanges = outcomes.contains { $0.toolID != addEvent && !$0.failed && $0.effect != .read }
        var lines: [String] = []
        switch added.count {
        case 0:
            if result.continuation == nil { lines.append(string("siri.event.none")) }
            if addFailed { lines.append(string("siri.event.details")) }
        case 1:
            lines.append(addedLine(added[0], locale: locale, zone: zone))
        default:
            lines.append(String(format: string("siri.event.many"), added.count))
        }
        if otherChanges { lines.append(string("siri.event.others")) }
        if filledExtras, !added.isEmpty { lines.append(string("siri.event.extras")) }
        if let continuation = result.spokenContinuation { lines.append(continuation) }
        return Report(event: added.first, line: lines.joined(separator: " "))
    }

    private static func addedLine(_ event: AddedEvent, locale: Locale, zone: TimeZone) -> String {
        let title = quoted(event.title, limit: CalendarPlugin.titleLimit)
        let day = readableDay(event.start, locale: locale, zone: zone)
        if event.allDay { return String(format: string("siri.event.added.allDay"), title, day) }
        return String(
            format: string("siri.event.added"), title, day, clock(event.start, locale: locale, zone: zone),
            clock(event.end, locale: locale, zone: zone))
    }

    private static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key)
    }
}

extension Calendar {
    fileprivate func withZone(_ zone: TimeZone) -> Calendar {
        var copy = self
        copy.timeZone = zone
        return copy
    }
}
