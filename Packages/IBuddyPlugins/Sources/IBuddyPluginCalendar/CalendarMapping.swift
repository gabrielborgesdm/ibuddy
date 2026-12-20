internal import CryptoKit
internal import Foundation

/// Turns what the system holds into what the plugin shows: names, ids, and the rules about what is listed.
enum CalendarMapping {
    /// The text for an invitation the user hasn't answered.
    static var invitationTitle: String { String(localized: "calendar.invitation.title", bundle: .module) }
    /// The text for a location that holds meeting details.
    static var onlineMeeting: String { String(localized: "calendar.location.online", bundle: .module) }

    // MARK: Ids

    /// An id that carries no text from the event: the first 16 hex characters of a SHA-256.
    static func opaqueID(for identifier: String) -> String {
        SHA256.hash(data: Data(identifier.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Calendar names

    /// What a calendar is called, over every calendar the user has.
    struct Name: Sendable, Hashable {
        let display: String
        let base: String
    }

    /// Names for every calendar, by id.
    ///
    /// - An email-shaped title becomes the account kind and a number, "Google 2". The number is the calendar's
    ///   place among all calendars of that kind named after an address, sorted by identifier, so it never depends
    ///   on what a listing shows.
    /// - Two calendars with the same name get their account kind added, "Work (iCloud)". A calendar called
    ///   "Default" or "Default calendar" always does, so the bare words only ever mean the default calendar.
    static func names(for calendars: [StoredCalendar]) -> [String: Name] {
        var bases: [String: String] = [:]
        for kind in AccountKind.allCases {
            let emailNamed = calendars.filter { $0.accountKind == kind && looksLikeEmail($0.title) }
                .sorted { $0.id < $1.id }
            for (index, calendar) in emailNamed.enumerated() { bases[calendar.id] = "\(kind.rawValue) \(index + 1)" }
        }
        for calendar in calendars where bases[calendar.id] == nil {
            bases[calendar.id] = readable(calendar.title, limit: EventText.titleLimit)
        }
        var counts: [String: Int] = [:]
        for base in bases.values { counts[fold(base), default: 0] += 1 }
        var result: [String: Name] = [:]
        var taken: [String: Int] = [:]
        for calendar in calendars.sorted(by: { $0.id < $1.id }) {
            let base = bases[calendar.id] ?? readable(calendar.title, limit: EventText.titleLimit)
            let key = fold(base)
            var display = base
            if counts[key, default: 0] > 1 || isDefaultWord(base) {
                display = "\(base) (\(calendar.accountKind.rawValue))"
            }
            taken[fold(display), default: 0] += 1
            if let count = taken[fold(display)], count > 1 { display += " \(count)" }
            result[calendar.id] = Name(display: display, base: base)
        }
        return result
    }

    /// Whether `title` is the bare word that always names the default calendar.
    static func isDefaultWord(_ title: String) -> Bool {
        ["default", "default calendar", "the default calendar"].contains(fold(title))
    }

    static func looksLikeEmail(_ text: String) -> Bool {
        text.range(of: "[^\\s@]+@[^\\s@]+\\.[^\\s@]+", options: .regularExpression) != nil
    }

    static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func info(for calendar: StoredCalendar, names: [String: Name]) -> CalendarInfo {
        let name = names[calendar.id]
        return CalendarInfo(
            id: calendar.id, name: name?.display ?? readable(calendar.title, limit: EventText.titleLimit),
            baseName: name?.base ?? readable(calendar.title, limit: EventText.titleLimit),
            canTakeEvents: calendar.allowsChanges)
    }

    // MARK: Events

    /// Text another person or app wrote, as the model and the card may read it: without hidden characters or line
    /// breaks, and cut to `limit` characters.
    static func readable(_ text: String, limit: Int) -> String {
        String(EventText.clean(text).prefix(limit))
    }

    /// What the plugin shows for `event`, or `nil` when it isn't listed: cancelled events and declined invitations.
    static func item(
        from event: StoredEvent, in calendar: StoredCalendar?, names: [String: Name]
    ) -> EventItem? {
        guard !event.isCancelled else { return nil }
        let user = event.attendees.first { $0.isCurrentUser }
        if user?.response == .declined { return nil }
        let limit = EventText.titleLimit
        let calendarName = names[event.calendarID]?.display ?? readable(calendar?.title ?? "", limit: limit)
        let othersOnIt = event.attendees.contains { !$0.isCurrentUser } || event.organizerIsCurrentUser == false
        // Its title is hidden when the user hasn't accepted it, and also when the user isn't on it at all, as with an
        // invitation sent to an address that is an alias of the user's, because anyone can write that title.
        let notOnIt = user == nil && !event.attendees.isEmpty
        let unanswered = (user?.response == .pending || notOnIt) && event.organizerIsCurrentUser != true
        let restriction: EventRestriction =
            if othersOnIt || unanswered {
                .otherPeople
            } else if calendar?.allowsChanges == false {
                .readOnlyCalendar
            } else {
                .none
            }
        return EventItem(
            id: opaqueID(for: event.identifier),
            title: unanswered ? invitationTitle : readable(event.title, limit: limit),
            start: event.start, end: event.end, allDay: event.allDay, calendar: calendarName,
            location: unanswered
                ? nil
                : LocationRule.display(
                    event.location.map { readable($0, limit: EventText.locationLimit) }, onlineMeeting: onlineMeeting),
            repeats: event.repeats, restriction: restriction, isUnansweredInvitation: unanswered,
            alertsMinutesBefore: event.alertsMinutesBefore)
    }
}
