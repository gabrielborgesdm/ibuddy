#if DEBUG
    public import Foundation
    internal import Synchronization

    /// A calendar store in memory, for tests, previews and evals.
    ///
    /// It applies the same rules as the real store, through the same mapping: names, ids, what is listed and
    /// what can be changed.
    public final class FakeCalendarStore: CalendarStore {
        private struct State {
            var calendars: [StoredCalendar]
            var defaultID: String?
            var events: [StoredEvent]
            var nextID = 1
        }

        private let state: Mutex<State>

        /// Creates a store.
        ///
        /// - Parameters:
        ///   - calendars: The calendars it holds.
        ///   - events: The events it starts with.
        ///   - defaultCalendarID: The default calendar for new events. `nil` means the first calendar that allows
        ///     changes.
        public init(
            calendars: [StoredCalendar] = [StoredCalendar(id: "home", title: "Home")], events: [StoredEvent] = [],
            defaultCalendarID: String? = nil
        ) {
            let fallback = calendars.first(where: \.allowsChanges)?.id
            state = Mutex(State(calendars: calendars, defaultID: defaultCalendarID ?? fallback, events: events))
        }

        /// Everything the store holds, as it is now.
        public var storedEvents: [StoredEvent] { state.withLock { $0.events } }

        /// Changes which calendar is the default, as the user could in Settings.
        public func setDefaultCalendar(id: String?) { state.withLock { $0.defaultID = id } }

        /// Adds an event that was there before the test began.
        public func insert(_ event: StoredEvent) { state.withLock { $0.events.append(event) } }

        public func calendars() async throws -> [CalendarInfo] {
            state.withLock { state in
                let names = CalendarMapping.names(for: state.calendars)
                return state.calendars.map { CalendarMapping.info(for: $0, names: names) }
            }
        }

        public func defaultCalendar() async throws -> CalendarInfo? {
            state.withLock { state in
                let names = CalendarMapping.names(for: state.calendars)
                guard let id = state.defaultID,
                    let calendar = state.calendars.first(where: { $0.id == id && $0.allowsChanges })
                else { return nil }
                return CalendarMapping.info(for: calendar, names: names)
            }
        }

        public func events(from start: Date, to end: Date, calendarID: String?) async throws -> [EventItem] {
            state.withLock { state in
                let names = CalendarMapping.names(for: state.calendars)
                return state.events.compactMap { event in
                    guard event.start < end, event.end > start else { return nil }
                    if let calendarID, event.calendarID != calendarID { return nil }
                    return CalendarMapping.item(
                        from: event, in: state.calendars.first { $0.id == event.calendarID }, names: names)
                }
            }
        }

        public func occurrences(id: String, near start: Date) async throws -> [EventItem] {
            state.withLock { state in
                let names = CalendarMapping.names(for: state.calendars)
                return state.events.compactMap { event in
                    guard CalendarMapping.opaqueID(for: event.identifier) == id,
                        abs(event.start.timeIntervalSince(start)) <= 86_400
                    else { return nil }
                    return CalendarMapping.item(
                        from: event, in: state.calendars.first { $0.id == event.calendarID }, names: names)
                }
            }
        }

        public func add(_ event: PlannedEvent, calendarID: String?) async throws -> EventItem {
            try state.withLock { state in
                guard let id = calendarID ?? state.defaultID else { throw CalendarStoreError.noDefaultCalendar }
                guard let calendar = state.calendars.first(where: { $0.id == id && $0.allowsChanges }) else {
                    throw CalendarStoreError.calendarUnavailable
                }
                var stored = StoredEvent(
                    identifier: "fake-\(state.nextID)", title: event.title, start: event.start, end: event.end,
                    allDay: event.allDay, calendarID: calendar.id, organizerIsCurrentUser: true,
                    alertsMinutesBefore: event.alertsMinutesBefore)
                state.nextID += 1
                if case .set(let location) = event.location { stored.location = location }
                state.events.append(stored)
                let names = CalendarMapping.names(for: state.calendars)
                guard let item = CalendarMapping.item(from: stored, in: calendar, names: names) else {
                    throw CalendarStoreError.saveFailed
                }
                return item
            }
        }

        public func update(id: String, start: Date, to event: PlannedEvent) async throws -> EventItem {
            try state.withLock { state in
                guard let index = Self.index(of: id, at: start, in: state) else {
                    throw CalendarStoreError.eventNotFound
                }
                try Self.check(state.events[index], in: state)
                state.events[index].title = event.title
                state.events[index].start = event.start
                state.events[index].end = event.end
                state.events[index].allDay = event.allDay
                state.events[index].alertsMinutesBefore = event.alertsMinutesBefore
                switch event.location {
                case .keep: break
                case .remove: state.events[index].location = nil
                case .set(let location): state.events[index].location = location
                }
                let names = CalendarMapping.names(for: state.calendars)
                let stored = state.events[index]
                guard
                    let item = CalendarMapping.item(
                        from: stored, in: state.calendars.first { $0.id == stored.calendarID }, names: names)
                else { throw CalendarStoreError.saveFailed }
                return item
            }
        }

        public func delete(id: String, start: Date) async throws {
            try state.withLock { state in
                guard let index = Self.index(of: id, at: start, in: state) else {
                    throw CalendarStoreError.eventNotFound
                }
                try Self.check(state.events[index], in: state)
                state.events.remove(at: index)
            }
        }

        private static func index(of id: String, at start: Date, in state: State) -> Int? {
            state.events.firstIndex {
                CalendarMapping.opaqueID(for: $0.identifier) == id && abs($0.start.timeIntervalSince(start)) < 1
            }
        }

        /// The store's own refusal, whatever the tools checked first.
        private static func check(_ event: StoredEvent, in state: State) throws {
            if event.attendees.contains(where: { !$0.isCurrentUser }) || event.organizerIsCurrentUser == false {
                throw CalendarStoreError.otherPeople
            }
            if state.calendars.first(where: { $0.id == event.calendarID })?.allowsChanges == false {
                throw CalendarStoreError.readOnlyCalendar
            }
        }
    }
#endif
