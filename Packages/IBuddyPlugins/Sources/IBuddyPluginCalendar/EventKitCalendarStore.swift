internal import EventKit
public import Foundation

/// The user's calendars, through EventKit.
///
/// It is the only file that imports EventKit. It never reads an event's notes, attendees' addresses, organizer,
/// URL or map coordinates: it looks at attendees and the organizer only to say whether other people are on an
/// event. It doesn't ask for access. The plugin's tools ask through the permissions broker before they get here.
public actor EventKitCalendarStore: CalendarStore {
    /// Creates the store.
    public init() {}

    /// An event store opened for one operation.
    ///
    /// A store that outlives the permission prompt keeps the empty view it had before access was granted, so each
    /// operation opens its own.
    private static func openStore() -> EKEventStore { EKEventStore() }

    // MARK: Reading

    public func calendars() async throws -> [CalendarInfo] {
        let calendars = Self.stored(Self.openStore().calendars(for: .event))
        let names = CalendarMapping.names(for: calendars)
        return calendars.map { CalendarMapping.info(for: $0, names: names) }
    }

    public func defaultCalendar() async throws -> CalendarInfo? {
        let store = Self.openStore()
        guard let calendar = store.defaultCalendarForNewEvents, calendar.allowsContentModifications else { return nil }
        let all = Self.stored(store.calendars(for: .event))
        let names = CalendarMapping.names(for: all)
        return all.first { $0.id == calendar.calendarIdentifier }.map { CalendarMapping.info(for: $0, names: names) }
    }

    public func events(from start: Date, to end: Date, calendarID: String?) async throws -> [EventItem] {
        let store = Self.openStore()
        let calendars = try calendarsFor(calendarID, in: store)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return Self.items(from: store.events(matching: predicate), in: store)
    }

    public func occurrences(id: String, near start: Date) async throws -> [EventItem] {
        let store = Self.openStore()
        let events = Self.candidates(near: start, in: store).filter {
            CalendarMapping.opaqueID(for: $0.eventIdentifier ?? $0.calendarItemIdentifier) == id
        }
        return Self.items(from: events, in: store)
    }

    // MARK: Writing

    public func add(_ event: PlannedEvent, calendarID: String?) async throws -> EventItem {
        let store = Self.openStore()
        guard let target = calendarID.map({ store.calendar(withIdentifier: $0) }) ?? store.defaultCalendarForNewEvents
        else { throw CalendarStoreError.noDefaultCalendar }
        guard target.allowsContentModifications else { throw CalendarStoreError.calendarUnavailable }
        let created = EKEvent(eventStore: store)
        created.calendar = target
        Self.apply(event, to: created)
        // Attendees are never set.
        do {
            try store.save(created, span: .thisEvent, commit: true)
        } catch {
            throw CalendarStoreError.saveFailed
        }
        guard let item = Self.items(from: [created], in: store).first else { throw CalendarStoreError.saveFailed }
        return item
    }

    public func update(id: String, start: Date, to event: PlannedEvent) async throws -> EventItem {
        let store = Self.openStore()
        let target = try Self.occurrence(id: id, at: start, in: store)
        try Self.checkChangeable(target, in: store)
        Self.apply(event, to: target)
        do {
            // Only this occurrence changes, never the series.
            try store.save(target, span: .thisEvent, commit: true)
        } catch {
            throw CalendarStoreError.saveFailed
        }
        guard let item = Self.items(from: [target], in: store).first else { throw CalendarStoreError.saveFailed }
        return item
    }

    public func delete(id: String, start: Date) async throws {
        let store = Self.openStore()
        let target = try Self.occurrence(id: id, at: start, in: store)
        try Self.checkChangeable(target, in: store)
        do {
            try store.remove(target, span: .thisEvent, commit: true)
        } catch {
            throw CalendarStoreError.saveFailed
        }
    }

    // MARK: Finding

    private func calendarsFor(_ id: String?, in store: EKEventStore) throws -> [EKCalendar]? {
        guard let id else { return nil }
        guard let calendar = store.calendar(withIdentifier: id) else { throw CalendarStoreError.calendarUnavailable }
        return [calendar]
    }

    /// The events within a day of `start`: the places to look for one occurrence.
    private static func candidates(near start: Date, in store: EKEventStore) -> [EKEvent] {
        let predicate = store.predicateForEvents(
            withStart: start.addingTimeInterval(-86_400), end: start.addingTimeInterval(2 * 86_400), calendars: nil)
        return store.events(matching: predicate)
    }

    private static func occurrence(id: String, at start: Date, in store: EKEventStore) throws -> EKEvent {
        let match = candidates(near: start, in: store).first { event in
            CalendarMapping.opaqueID(for: event.eventIdentifier ?? event.calendarItemIdentifier) == id
                && abs(normalizedStart(of: event).timeIntervalSince(start)) < 1
        }
        guard let match else { throw CalendarStoreError.eventNotFound }
        return match
    }

    /// The store's own refusal for other people and read-only calendars, whatever the tools checked first.
    private static func checkChangeable(_ event: EKEvent, in store: EKEventStore) throws {
        switch items(from: [event], in: store).first?.restriction ?? .none {
        case .none: break
        case .otherPeople: throw CalendarStoreError.otherPeople
        case .readOnlyCalendar: throw CalendarStoreError.readOnlyCalendar
        }
    }

    // MARK: Mapping

    private static func stored(_ calendars: [EKCalendar]) -> [StoredCalendar] {
        calendars.map {
            StoredCalendar(
                id: $0.calendarIdentifier, title: $0.title, accountKind: accountKind(of: $0.source),
                allowsChanges: $0.allowsContentModifications)
        }
    }

    private static func accountKind(of source: EKSource?) -> AccountKind {
        guard let source else { return .other }
        switch source.sourceType {
        case .local: return .device
        case .exchange: return .exchange
        case .subscribed, .birthdays: return .subscribed
        case .mobileMe: return .iCloud
        case .calDAV:
            let title = source.title.lowercased()
            if title.contains("icloud") { return .iCloud }
            if title.contains("google") || title.contains("gmail") { return .google }
            return .other
        @unknown default: return .other
        }
    }

    private static func items(from events: [EKEvent], in store: EKEventStore) -> [EventItem] {
        let calendars = stored(store.calendars(for: .event))
        let names = CalendarMapping.names(for: calendars)
        return events.compactMap { event in
            CalendarMapping.item(
                from: storedEvent(event), in: calendars.first { $0.id == event.calendar?.calendarIdentifier },
                names: names)
        }
    }

    /// An all-day event starts at the start of its first day, wherever EventKit puts it within the day.
    private static func normalizedStart(of event: EKEvent) -> Date {
        event.isAllDay ? Calendar.current.startOfDay(for: event.startDate) : event.startDate
    }

    private static func storedEvent(_ event: EKEvent) -> StoredEvent {
        let calendar = Calendar.current
        let start = normalizedStart(of: event)
        var end: Date = event.endDate
        if event.isAllDay {
            // EventKit ends an all-day event within its last day. The plugin ends it at the start of the next.
            let lastDay = max(calendar.startOfDay(for: event.endDate), start)
            end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        }
        // Notes, URLs, attendees' addresses and map coordinates are never read.
        return StoredEvent(
            identifier: event.eventIdentifier ?? event.calendarItemIdentifier, title: event.title ?? "",
            location: event.location, start: start, end: end, allDay: event.isAllDay,
            calendarID: event.calendar?.calendarIdentifier ?? "", repeats: event.hasRecurrenceRules,
            isCancelled: event.status == .canceled,
            attendees: (event.attendees ?? []).map {
                StoredAttendee(isCurrentUser: $0.isCurrentUser, response: response(of: $0.participantStatus))
            },
            organizerIsCurrentUser: event.organizer?.isCurrentUser,
            alertsMinutesBefore: (event.alarms ?? []).compactMap { minutesBefore($0, start: start) })
    }

    private static func response(of status: EKParticipantStatus) -> AttendeeResponse {
        switch status {
        case .pending: .pending
        case .declined: .declined
        case .tentative: .tentative
        default: .accepted
        }
    }

    private static func minutesBefore(_ alarm: EKAlarm, start: Date) -> Int? {
        if let date = alarm.absoluteDate { return max(Int(start.timeIntervalSince(date) / 60), 0) }
        guard alarm.relativeOffset <= 0 else { return nil }
        return Int(-alarm.relativeOffset / 60)
    }

    /// Writes `plan` to `event`: only what the plan holds, which the user approved.
    private static func apply(_ plan: PlannedEvent, to event: EKEvent) {
        // The alerts as they are now, read against the start they were set for, before the start changes.
        let currentAlerts = (event.alarms ?? []).compactMap { minutesBefore($0, start: event.startDate) }
        event.title = plan.title
        event.isAllDay = plan.allDay
        event.startDate = plan.start
        // EventKit ends an all-day event within its last day.
        event.endDate = plan.allDay ? plan.end.addingTimeInterval(-1) : plan.end
        switch plan.location {
        case .keep: break
        case .remove: event.location = nil
        case .set(let location): event.location = location
        }
        // An alert EventKit holds that this plugin can't read, such as one set by location, stays unless the
        // alerts were changed.
        guard EventPlanning.alertsNeedWriting(current: currentAlerts, planned: plan.alertsMinutesBefore) else { return }
        for alarm in event.alarms ?? [] { event.removeAlarm(alarm) }
        for minutes in plan.alertsMinutesBefore { event.addAlarm(EKAlarm(relativeOffset: -Double(minutes) * 60)) }
    }
}
