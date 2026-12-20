public import Foundation

/// Which kind of account a calendar belongs to.
public enum AccountKind: String, Sendable, Hashable, CaseIterable {
    case iCloud = "iCloud"
    case google = "Google"
    case exchange = "Exchange"
    case device = "On My iPhone"
    case subscribed = "Subscribed"
    case other = "Other"
}

/// A calendar as the system holds it, before the plugin names it.
public struct StoredCalendar: Sendable, Hashable {
    /// The system's identifier for it.
    public var id: String
    /// Its title, which may be an email address.
    public var title: String
    /// The kind of account it belongs to.
    public var accountKind: AccountKind
    /// Whether events can be added, changed and deleted in it.
    public var allowsChanges: Bool

    /// Creates a stored calendar.
    public init(id: String, title: String, accountKind: AccountKind = .iCloud, allowsChanges: Bool = true) {
        self.id = id
        self.title = title
        self.accountKind = accountKind
        self.allowsChanges = allowsChanges
    }
}

/// How an invitee answered.
public enum AttendeeResponse: Sendable, Hashable {
    case pending, accepted, declined, tentative
}

/// A person on an event.
public struct StoredAttendee: Sendable, Hashable {
    /// Whether it is the user.
    public var isCurrentUser: Bool
    /// How they answered.
    public var response: AttendeeResponse

    /// Creates an attendee.
    public init(isCurrentUser: Bool = false, response: AttendeeResponse = .accepted) {
        self.isCurrentUser = isCurrentUser
        self.response = response
    }
}

/// An event as the system holds it.
///
/// The plugin turns it into an ``EventItem`` and drops the rest.
public struct StoredEvent: Sendable, Hashable {
    /// The system's identifier.
    ///
    /// It can hold text that whoever sent an invitation chose.
    public var identifier: String
    public var title: String
    public var location: String?
    /// Notes.
    ///
    /// The live store never reads them. This exists so tests can show they stay out.
    public var notes: String?
    /// A URL.
    ///
    /// The live store never reads it. This exists so tests can show it stays out.
    public var url: URL?
    public var start: Date
    /// For an all-day event, the start of the day after its last day.
    public var end: Date
    public var allDay: Bool
    public var calendarID: String
    public var repeats: Bool
    public var isCancelled: Bool
    public var attendees: [StoredAttendee]
    /// Whether the user organised it, or `nil` when it has no organizer, which differs from `false`.
    public var organizerIsCurrentUser: Bool?  // swiftlint:disable:this discouraged_optional_boolean
    public var alertsMinutesBefore: [Int]

    // swiftlint:disable discouraged_optional_boolean
    /// Creates a stored event.
    public init(
        identifier: String = UUID().uuidString, title: String, location: String? = nil, notes: String? = nil,
        url: URL? = nil, start: Date, end: Date, allDay: Bool = false, calendarID: String, repeats: Bool = false,
        isCancelled: Bool = false, attendees: [StoredAttendee] = [], organizerIsCurrentUser: Bool? = nil,
        alertsMinutesBefore: [Int] = []
    ) {
        self.identifier = identifier
        self.title = title
        self.location = location
        self.notes = notes
        self.url = url
        self.start = start
        self.end = end
        self.allDay = allDay
        self.calendarID = calendarID
        self.repeats = repeats
        self.isCancelled = isCancelled
        self.attendees = attendees
        self.organizerIsCurrentUser = organizerIsCurrentUser
        self.alertsMinutesBefore = alertsMinutesBefore
    }
    // swiftlint:enable discouraged_optional_boolean
}
