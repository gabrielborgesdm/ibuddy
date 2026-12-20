internal import Foundation
internal import IBuddyPluginSDK

/// Which calendar an event goes in.
enum CalendarRequest: Sendable, Hashable {
    /// The default calendar for new events.
    case defaultCalendar
    /// The calendar with this name.
    case named(String)

    /// "default" and "default calendar", ignoring case, always mean the default calendar.
    init(_ text: String?) {
        let cleaned = text.map(EventText.clean) ?? ""
        if cleaned.isEmpty || CalendarMapping.isDefaultWord(cleaned) {
            self = .defaultCalendar
        } else {
            self = .named(cleaned)
        }
    }
}

/// An event to add: what will be written, and where.
struct AddPlan: Sendable, Hashable {
    let event: PlannedEvent
    let calendar: CalendarRequest
}

/// Why a call can't be turned into an event.
///
/// Messages contain no text from the calendar.
enum PlanError: Error, Hashable {
    case titleMissing
    case titleTooLong
    case locationTooLong
    case unreadableStart(String)
    case unreadableEnd(String)
    case endNotAfterStart
    case badLength
    case tooManyAlerts
    case badAlert
    case nothingToChange

    var message: String {
        switch self {
        case .titleMissing: "The event needs a title."
        case .titleTooLong: "The title is longer than \(EventText.titleLimit) characters. Use a shorter title."
        case .locationTooLong: "The location is longer than \(EventText.locationLimit) characters. Use a shorter one."
        case .unreadableStart(let text): "Couldn't read the start '\(text)'. \(EventDates.dateHelp)"
        case .unreadableEnd(let text): "Couldn't read the end '\(text)'. \(EventDates.dateHelp)"
        case .endNotAfterStart: "The end must be after the start."
        case .badLength: "The length must be a whole number of minutes greater than zero."
        case .tooManyAlerts: "An event can have at most \(EventPlanning.alertLimit) alerts."
        case .badAlert: "An alert is a whole number of minutes before the start, zero or more."
        case .nothingToChange: "Nothing was asked to change. Give at least one new value."
        }
    }
}

/// The event a change or deletion names, exactly as `list_events` gave it.
struct EventIdentity: Sendable, Hashable {
    let id: String
    let title: String
    /// `nil` when the start couldn't be read.
    let start: EventDates.Parsed?
    let startText: String
    let repeats: Bool
    let calendar: String

    private init(
        id: String, title: String, startText: String, repeats: Bool, calendar: String, in zone: TimeZone
    ) {
        self.id = id
        self.title = title
        self.startText = startText
        self.start = EventDates.parse(startText, in: zone)
        self.repeats = repeats
        self.calendar = calendar
    }

    /// The identity in `arguments`, or `nil` when a field is missing.
    init?(_ arguments: JSONValue, in zone: TimeZone) {
        guard let id = arguments["id"]?.stringValue, let title = arguments["title"]?.stringValue,
            let startText = arguments["start"]?.stringValue, let repeats = arguments["repeats"]?.boolValue,
            let calendar = arguments["calendar"]?.stringValue
        else { return nil }
        self.init(id: id, title: title, startText: startText, repeats: repeats, calendar: calendar, in: zone)
    }

    /// The identity in `arguments`, with an empty value for any field that is missing, for a confirmation that
    /// must always say something.
    init(lenient arguments: JSONValue, in zone: TimeZone) {
        self.init(
            id: arguments["id"]?.stringValue ?? "", title: arguments["title"]?.stringValue ?? "",
            startText: arguments["start"]?.stringValue ?? "", repeats: arguments["repeats"]?.boolValue ?? false,
            calendar: arguments["calendar"]?.stringValue ?? "", in: zone)
    }
}

/// The new values a change asks for.
///
/// A value left out stays as it is.
struct EventChanges: Sendable, Hashable {
    var newTitle: String?
    var newStartText: String?
    var newStart: EventDates.Parsed?
    var newEndText: String?
    var newEnd: EventDates.Parsed?
    var newLengthMinutes: Int?
    /// An empty location removes the one the event has.
    var newLocation: String?
    /// An empty list removes the alerts.
    var newAlertsMinutesBefore: [Int]?

    init(_ arguments: JSONValue, in zone: TimeZone) {
        newTitle = arguments["new_title"]?.stringValue.map(EventText.clean)
        newStartText = arguments["new_start"]?.stringValue
        newStart = newStartText.flatMap { EventDates.parse($0, in: zone) }
        newEndText = arguments["new_end"]?.stringValue
        newEnd = newEndText.flatMap { EventDates.parse($0, in: zone) }
        newLengthMinutes = arguments["new_length_minutes"]?.numberValue.map { Int($0) }
        newLocation = arguments["new_location"]?.stringValue.map(EventText.clean)
        newAlertsMinutesBefore = arguments["new_alerts_minutes_before"]?.arrayValue?.compactMap {
            $0.numberValue.map { Int($0) }
        }
    }

    var isEmpty: Bool {
        newTitle == nil && newStartText == nil && newEndText == nil && newLengthMinutes == nil
            && newLocation == nil && newAlertsMinutesBefore == nil
    }
}

/// Turning a call into the event that is written, with every default applied.
///
/// The confirmation's sentence and the write both come from the plan, so the user approves exactly what is saved.
enum EventPlanning {
    static let alertLimit = 3

    // MARK: Add

    static func planAdd(_ arguments: JSONValue, in zone: TimeZone) throws -> AddPlan {
        let title = EventText.clean(arguments["title"]?.stringValue ?? "")
        guard !title.isEmpty else { throw PlanError.titleMissing }
        guard title.count <= EventText.titleLimit else { throw PlanError.titleTooLong }
        guard let startText = arguments["start"]?.stringValue else { throw PlanError.unreadableStart("") }
        guard let start = EventDates.parse(startText, in: zone) else { throw PlanError.unreadableStart(startText) }
        let end = try resolvedEnd(
            start: start, endText: arguments["end"]?.stringValue,
            lengthMinutes: arguments["length_minutes"]?.numberValue, in: zone)
        let location = try plannedLocation(arguments["location"]?.stringValue)
        let alerts = try alerts(arguments["alerts_minutes_before"])
        return AddPlan(
            event: PlannedEvent(
                title: title, start: start.date, end: end, allDay: !start.hasTime, location: location ?? .remove,
                alertsMinutesBefore: alerts ?? []),
            calendar: CalendarRequest(arguments["calendar"]?.stringValue))
    }

    /// What a confirmation can still say about a call that `planAdd` refuses, or `nil` when the start can't be read.
    ///
    /// It names what is readable: the start, an end after it, a location within its cap, and up to three valid
    /// alerts. Nothing is written from it.
    static func readableAdd(_ arguments: JSONValue, in zone: TimeZone) -> PlannedEvent? {
        guard let startText = arguments["start"]?.stringValue, let start = EventDates.parse(startText, in: zone)
        else { return nil }
        let end =
            (try? resolvedEnd(
                start: start, endText: arguments["end"]?.stringValue,
                lengthMinutes: arguments["length_minutes"]?.numberValue, in: zone))
            ?? (try? resolvedEnd(start: start, endText: nil, lengthMinutes: nil, in: zone)) ?? start.date
        let location = ((try? plannedLocation(arguments["location"]?.stringValue)) ?? nil) ?? .remove
        let alerts = (arguments["alerts_minutes_before"]?.arrayValue ?? [])
            .compactMap { $0.numberValue }.filter { $0 >= 0 && $0 == $0.rounded() }.prefix(alertLimit).map { Int($0) }
        return PlannedEvent(
            title: EventText.clean(arguments["title"]?.stringValue ?? ""), start: start.date, end: end,
            allDay: !start.hasTime, location: location, alertsMinutesBefore: Array(alerts))
    }

    /// The end of an event that starts at `start`: the end given, the length given, or one hour (all day for a
    /// date-only start).
    ///
    /// For an all-day event the end is the start of the day after its last day.
    private static func resolvedEnd(
        start: EventDates.Parsed, endText: String?, lengthMinutes: Double?, in zone: TimeZone
    ) throws -> Date {
        let calendar = EventDates.calendar(zone)
        if let endText {
            guard let parsed = EventDates.parse(endText, in: zone) else { throw PlanError.unreadableEnd(endText) }
            let end = start.hasTime ? parsed.date : EventDates.startOfNextDay(after: parsed.date, in: zone)
            guard end > start.date else { throw PlanError.endNotAfterStart }
            return end
        }
        if let lengthMinutes {
            guard lengthMinutes >= 1, lengthMinutes == lengthMinutes.rounded() else { throw PlanError.badLength }
            if start.hasTime { return start.date.addingTimeInterval(lengthMinutes * 60) }
        }
        if start.hasTime { return start.date.addingTimeInterval(3_600) }
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start.date)) ?? start.date
    }

    /// `nil` when no location was given.
    private static func plannedLocation(_ text: String?) throws -> PlannedLocation? {
        guard let text else { return nil }
        let cleaned = EventText.clean(text)
        guard cleaned.count <= EventText.locationLimit else { throw PlanError.locationTooLong }
        return cleaned.isEmpty ? PlannedLocation.remove : .set(cleaned)
    }

    /// `nil` when no alerts were given.
    ///
    /// At most three, none negative.
    private static func alerts(_ value: JSONValue?) throws -> [Int]? {
        guard let items = value?.arrayValue else { return nil }
        guard items.count <= alertLimit else { throw PlanError.tooManyAlerts }
        var minutes: [Int] = []
        for item in items {
            guard let number = item.numberValue, number >= 0, number == number.rounded() else {
                throw PlanError.badAlert
            }
            minutes.append(Int(number))
        }
        return minutes
    }

    // MARK: Change

    /// Whether the alerts of a stored event must be rewritten for `planned`.
    ///
    /// The plan holds only the alerts this plugin can read. When they are the same as the stored ones, nothing was
    /// changed, and writing them would drop the alerts it can't read.
    static func alertsNeedWriting(current: [Int], planned: [Int]) -> Bool {
        current.sorted() != planned.sorted()
    }

    /// The event after `changes`, from the stored `item`.
    static func planChange(  // swiftlint:disable:this cyclomatic_complexity
        _ changes: EventChanges, to item: EventItem, in zone: TimeZone
    ) throws -> PlannedEvent {
        guard !changes.isEmpty else { throw PlanError.nothingToChange }
        let calendar = EventDates.calendar(zone)
        let title = changes.newTitle ?? item.title
        if changes.newTitle != nil {
            guard !title.isEmpty else { throw PlanError.titleMissing }
            guard title.count <= EventText.titleLimit else { throw PlanError.titleTooLong }
        }
        var location = PlannedLocation.keep
        if let new = changes.newLocation {
            guard new.count <= EventText.locationLimit else { throw PlanError.locationTooLong }
            location = new.isEmpty ? .remove : .set(new)
        }
        var alerts = item.alertsMinutesBefore
        if let new = changes.newAlertsMinutesBefore {
            guard new.count <= alertLimit else { throw PlanError.tooManyAlerts }
            guard new.allSatisfy({ $0 >= 0 }) else { throw PlanError.badAlert }
            alerts = new
        }
        if let length = changes.newLengthMinutes, length < 1 { throw PlanError.badLength }

        var start = item.start
        var allDay = item.allDay
        var end = item.end
        if let text = changes.newStartText {
            guard let parsed = changes.newStart else { throw PlanError.unreadableStart(text) }
            let kindChanged = allDay == parsed.hasTime
            start = parsed.date
            allDay = !parsed.hasTime
            if kindChanged {
                end =
                    allDay
                    ? (calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? start)
                    : start.addingTimeInterval(3_600)
            } else if item.allDay {
                let days = calendar.dateComponents([.day], from: item.start, to: item.end).day ?? 1
                end = calendar.date(byAdding: .day, value: max(days, 1), to: calendar.startOfDay(for: start)) ?? start
            } else {
                end = start.addingTimeInterval(item.end.timeIntervalSince(item.start))
            }
        }
        if let text = changes.newEndText {
            guard let parsed = changes.newEnd else { throw PlanError.unreadableEnd(text) }
            end = allDay ? EventDates.startOfNextDay(after: parsed.date, in: zone) : parsed.date
        } else if let length = changes.newLengthMinutes, !allDay {
            end = start.addingTimeInterval(Double(length) * 60)
        }
        guard end > start else { throw PlanError.endNotAfterStart }
        return PlannedEvent(
            title: title, start: start, end: end, allDay: allDay, location: location, alertsMinutesBefore: alerts)
    }

    // MARK: Matching

    /// Whether the stored `item` is the event `identity` names: the same title and calendar ignoring case, the
    /// same start, and the same answer to whether it repeats.
    ///
    /// A start with a time matches only a timed event at the same minute. A date-only start matches only an
    /// all-day event on that date.
    static func matches(_ identity: EventIdentity, _ item: EventItem, in zone: TimeZone) -> Bool {
        guard let start = identity.start else { return false }
        guard EventText.same(identity.title, item.title), EventText.same(identity.calendar, item.calendar),
            identity.repeats == item.repeats
        else { return false }
        if item.allDay {
            return !start.hasTime && EventDates.sameDay(start.date, item.start, in: zone)
        }
        return start.hasTime && Int(start.date.timeIntervalSince1970 / 60) == Int(item.start.timeIntervalSince1970 / 60)
    }

    /// Whether the occurrence starts where `identity` says, whatever its title.
    static func startsAt(_ identity: EventIdentity, _ item: EventItem, in zone: TimeZone) -> Bool {
        guard let start = identity.start else { return false }
        if item.allDay { return !start.hasTime && EventDates.sameDay(start.date, item.start, in: zone) }
        return start.hasTime && Int(start.date.timeIntervalSince1970 / 60) == Int(item.start.timeIntervalSince1970 / 60)
    }
}
