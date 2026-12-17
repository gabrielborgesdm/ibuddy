internal import EventKit
public import Foundation

/// The user's reminders, through EventKit.
///
/// It doesn't ask for access. The plugin's tools ask through the permissions broker before they get here.
public actor EventKitReminderStore: ReminderStore {
    /// Creates the store.
    public init() {}

    /// An event store opened for one operation.
    ///
    /// A store that outlives the permission prompt keeps the empty view it had before access was granted, and
    /// then reports no lists and no default list, so each operation opens its own.
    private static func openStore() -> EKEventStore { EKEventStore() }

    public func listNames() async throws -> [String] {
        Self.openStore().calendars(for: .reminder).map(\.title)
    }

    public func incompleteReminders(
        inList list: String?, dueFrom: Date?, dueTo: Date?
    ) async throws -> [ReminderItem] {
        let store = Self.openStore()
        let calendars = try list.map { [try Self.calendar(named: $0, in: store)] }
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: dueFrom, ending: dueTo, calendars: calendars)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(Self.item(from:)))
            }
        }
    }

    public func addReminder(
        title: String, due: ReminderDue?, list: String?, priority: ReminderPriority
    ) async throws -> ReminderItem {
        let eventStore = Self.openStore()
        // Without a default list, the first list that can take new reminders will do.
        guard
            let target = try list.map({ try Self.calendar(named: $0, in: eventStore) })
                ?? eventStore.defaultCalendarForNewReminders()
                ?? eventStore.calendars(for: .reminder).first(where: \.allowsContentModifications)
        else { throw ReminderStoreError.noDefaultList }
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = title
        reminder.calendar = target
        reminder.priority = Self.eventKitPriority(priority)
        if let due {
            reminder.dueDateComponents = Self.components(for: due)
            // A due date alone shows in the list but doesn't notify. A timed reminder gets an alert.
            if due.hasTime { reminder.addAlarm(EKAlarm(absoluteDate: due.date)) }
        }
        try eventStore.save(reminder, commit: true)
        return Self.item(from: reminder)
    }

    // MARK: Mapping

    private static func calendar(named name: String, in eventStore: EKEventStore) throws -> EKCalendar {
        let calendars = eventStore.calendars(for: .reminder)
        guard let match = calendars.first(where: { $0.title == name }) else {
            throw ReminderStoreError.unknownList(name: name, available: calendars.map(\.title))
        }
        return match
    }

    private static func item(from reminder: EKReminder) -> ReminderItem {
        ReminderItem(
            id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: due(of: reminder),
            listName: reminder.calendar?.title ?? "", priority: priority(of: reminder.priority))
    }

    private static func due(of reminder: EKReminder) -> ReminderDue? {
        guard let components = reminder.dueDateComponents else { return nil }
        let calendar = components.calendar ?? .current
        guard let date = calendar.date(from: components) else { return nil }
        return ReminderDue(date: date, hasTime: components.hour != nil)
    }

    private static func components(for due: ReminderDue) -> DateComponents {
        let units: Set<Calendar.Component> =
            due.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
        var components = Calendar.current.dateComponents(units, from: due.date)
        components.calendar = Calendar.current
        return components
    }

    /// EventKit uses 1 to 4 for high, 5 for medium, 6 to 9 for low and 0 for none.
    private static func priority(of value: Int) -> ReminderPriority {
        switch value {
        case 1...4: .high
        case 5: .medium
        case 6...9: .low
        default: .none
        }
    }

    private static func eventKitPriority(_ priority: ReminderPriority) -> Int {
        switch priority {
        case .none: 0
        case .high: 1
        case .medium: 5
        case .low: 9
        }
    }
}
