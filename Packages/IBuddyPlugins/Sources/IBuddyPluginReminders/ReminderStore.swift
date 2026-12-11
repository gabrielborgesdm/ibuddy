public import Foundation

/// How urgent a reminder is.
public enum ReminderPriority: String, Sendable, Hashable, Codable, CaseIterable {
    case none, low, medium, high
}

/// When a reminder is due.
public struct ReminderDue: Sendable, Hashable, Codable {
    /// The moment.
    ///
    /// For a date without a time, this is the start of that day in the user's time zone.
    public let date: Date
    /// Whether the user gave a time, or only a day.
    public let hasTime: Bool

    /// Creates a due date.
    public init(date: Date, hasTime: Bool) {
        self.date = date
        self.hasTime = hasTime
    }
}

/// One reminder, as the plugin sees it.
public struct ReminderItem: Sendable, Hashable, Codable, Identifiable {
    /// A stable id from the store.
    public let id: String
    /// What to do.
    public let title: String
    /// When it is due, if it has a due date.
    public let due: ReminderDue?
    /// The name of the list it belongs to.
    public let listName: String
    /// How urgent it is.
    public let priority: ReminderPriority

    /// Creates a reminder.
    public init(
        id: String = UUID().uuidString, title: String, due: ReminderDue? = nil, listName: String,
        priority: ReminderPriority = .none
    ) {
        self.id = id
        self.title = title
        self.due = due
        self.listName = listName
        self.priority = priority
    }
}

/// What the plugin needs from the user's reminders.
///
/// The real one uses EventKit.
public protocol ReminderStore: Sendable {
    /// The names of the user's reminder lists.
    func listNames() async throws -> [String]

    /// The reminders that aren't completed.
    ///
    /// - Parameters:
    ///   - list: Only reminders in the list with exactly this name, or all lists when `nil`.
    ///   - dueFrom: Only reminders due at or after this moment. Reminders without a due date are left out.
    ///   - dueTo: Only reminders due before this moment. Reminders without a due date are left out.
    /// - Returns: The matching reminders.
    /// - Throws: ``ReminderStoreError/unknownList(name:available:)`` if `list` doesn't exist, or the store's error.
    func incompleteReminders(inList list: String?, dueFrom: Date?, dueTo: Date?) async throws -> [ReminderItem]

    /// Creates a reminder.
    ///
    /// - Parameters:
    ///   - title: What to do.
    ///   - due: When it is due.
    ///   - list: The exact name of the list, or `nil` for the default list.
    ///   - priority: How urgent it is.
    /// - Returns: The reminder that was created.
    /// - Throws: ``ReminderStoreError`` if the list doesn't exist or there is no default list, or the store's error.
    func addReminder(
        title: String, due: ReminderDue?, list: String?, priority: ReminderPriority
    ) async throws
        -> ReminderItem
}

/// Why a store couldn't do what was asked.
public enum ReminderStoreError: Error, Sendable, Hashable {
    /// There is no list with that name.
    case unknownList(name: String, available: [String])
    /// There is nowhere to put a new reminder.
    case noDefaultList
}
