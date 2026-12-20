public import Foundation

/// Why the assistant may not change an event.
public enum EventRestriction: String, Sendable, Hashable, Codable {
    /// Nothing stops it.
    case none
    /// Another person is on the event, or organised it. Changing it could notify them.
    case otherPeople
    /// The event's calendar doesn't allow changes.
    case readOnlyCalendar
}

/// One event, as the plugin sees it.
///
/// It holds only what the model needs. It never holds notes, attendees, an organizer, a URL or coordinates.
public struct EventItem: Sendable, Hashable, Codable, Identifiable {
    /// An opaque id.
    ///
    /// It carries no text from the event.
    public let id: String
    /// The title, or "Invitation (not answered)" for an invitation the user hasn't answered.
    public let title: String
    /// When it starts.
    ///
    /// For an all-day event, the start of its first day.
    public let start: Date
    /// When it ends.
    ///
    /// For an all-day event, the start of the day after its last day.
    public let end: Date
    /// Whether it lasts all day.
    public let allDay: Bool
    /// The display name of its calendar.
    public let calendar: String
    /// Where it happens, with meeting details replaced by "Online meeting".
    public let location: String?
    /// Whether it is one occurrence of a repeating event.
    public let repeats: Bool
    /// Why the assistant may not change it, if it may not.
    public let restriction: EventRestriction
    /// Whether it is an invitation from someone else that the user hasn't answered.
    public let isUnansweredInvitation: Bool
    /// Its alerts, in minutes before the start.
    public let alertsMinutesBefore: [Int]

    /// Whether the assistant may change or delete it.
    public var changeable: Bool { restriction == .none }

    /// Creates an item.
    public init(
        id: String, title: String, start: Date, end: Date, allDay: Bool = false, calendar: String,
        location: String? = nil, repeats: Bool = false, restriction: EventRestriction = .none,
        isUnansweredInvitation: Bool = false, alertsMinutesBefore: [Int] = []
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.calendar = calendar
        self.location = location
        self.repeats = repeats
        self.restriction = restriction
        self.isUnansweredInvitation = isUnansweredInvitation
        self.alertsMinutesBefore = alertsMinutesBefore
    }
}

/// A calendar, as the plugin names it.
public struct CalendarInfo: Sendable, Hashable, Identifiable {
    /// The store's identifier for it.
    public let id: String
    /// The name the model and the card use.
    ///
    /// It never shows an email address.
    public let name: String
    /// The name before an account was added to tell it apart from another calendar.
    public let baseName: String
    /// Whether events can be added to it.
    public let canTakeEvents: Bool

    /// Creates calendar info.
    public init(id: String, name: String, baseName: String? = nil, canTakeEvents: Bool = true) {
        self.id = id
        self.name = name
        self.baseName = baseName ?? name
        self.canTakeEvents = canTakeEvents
    }
}

/// What a plan does to an event's location.
public enum PlannedLocation: Sendable, Hashable {
    /// Leaves it as it is. Only a change uses this.
    case keep
    /// Has none, or removes the one it has.
    case remove
    /// Sets it to this text.
    case set(String)
}

/// What an event looks like once everything the call will write has been decided.
public struct PlannedEvent: Sendable, Hashable {
    /// The title, cleaned of line breaks and hidden characters.
    public let title: String
    /// When it starts.
    public let start: Date
    /// When it ends.
    ///
    /// For an all-day event, the start of the day after its last day.
    public let end: Date
    /// Whether it lasts all day.
    public let allDay: Bool
    /// What happens to its location.
    public let location: PlannedLocation
    /// Its alerts, in minutes before the start.
    public let alertsMinutesBefore: [Int]

    /// Creates a plan.
    public init(
        title: String, start: Date, end: Date, allDay: Bool, location: PlannedLocation,
        alertsMinutesBefore: [Int]
    ) {
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.location = location
        self.alertsMinutesBefore = alertsMinutesBefore
    }
}

/// What the plugin needs from the user's calendars.
///
/// The real one uses EventKit. The protocol has no way to read notes, attendees, an organizer, a URL or
/// coordinates.
public protocol CalendarStore: Sendable {
    /// Every calendar that holds events, named as the model sees them.
    func calendars() async throws -> [CalendarInfo]

    /// The calendar new events go to when none is named, if there is one that can take events.
    func defaultCalendar() async throws -> CalendarInfo?

    /// The events that overlap `start..<end`, without cancelled events and declined invitations.
    ///
    /// - Parameters:
    ///   - start: The start of the range.
    ///   - end: The end of the range.
    ///   - calendarID: Only events in this calendar, or every calendar when `nil`.
    /// - Returns: The events that match.
    /// - Throws: When the calendar can't be read.
    func events(from start: Date, to end: Date, calendarID: String?) async throws -> [EventItem]

    /// The events with this opaque id that start near `start`: the candidates for one occurrence.
    func occurrences(id: String, near start: Date) async throws -> [EventItem]

    /// Creates an event in the calendar with `calendarID`, or in the default calendar when `nil`.
    ///
    /// - Throws: ``CalendarStoreError`` when the calendar can't take events or there is no default.
    func add(_ event: PlannedEvent, calendarID: String?) async throws -> EventItem

    /// Replaces the occurrence of event `id` that starts at `start` with `event`. Only that occurrence changes.
    ///
    /// - Throws: ``CalendarStoreError`` when the event is gone, has other people on it or is read-only.
    func update(id: String, start: Date, to event: PlannedEvent) async throws -> EventItem

    /// Deletes the occurrence of event `id` that starts at `start`. Only that occurrence goes.
    ///
    /// - Throws: ``CalendarStoreError`` when the event is gone, has other people on it or is read-only.
    func delete(id: String, start: Date) async throws
}

/// Why a store couldn't do what was asked.
///
/// Descriptions never contain text from the calendar.
public enum CalendarStoreError: Error, Sendable, Hashable, LocalizedError {
    /// There is nowhere to put a new event.
    case noDefaultCalendar
    /// The calendar doesn't exist or can't take events.
    case calendarUnavailable
    /// The event is gone.
    case eventNotFound
    /// Another person is on the event.
    case otherPeople
    /// The event's calendar doesn't allow changes.
    case readOnlyCalendar
    /// The system refused to save.
    case saveFailed

    public var errorDescription: String? {
        switch self {
        case .noDefaultCalendar: "There is no default calendar for new events."
        case .calendarUnavailable: "That calendar can't take events."
        case .eventNotFound: "The event wasn't found. List the events again."
        case .otherPeople: "Events with other people have to be changed in Calendar."
        case .readOnlyCalendar: "That calendar can't be changed."
        case .saveFailed: "Calendar couldn't save the change."
        }
    }
}
