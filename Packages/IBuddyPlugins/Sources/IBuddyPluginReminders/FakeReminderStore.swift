#if DEBUG
    public import Foundation
    internal import Synchronization

    /// A reminder store in memory, for tests, previews and evals.
    public final class FakeReminderStore: ReminderStore {
        private struct State {
            var lists: [String]
            var defaultList: String
            var reminders: [ReminderItem]
            var added: [ReminderItem] = []
        }

        private let state: Mutex<State>

        /// Creates a store.
        public init(
            lists: [String] = ["Reminders"], defaultList: String? = nil, reminders: [ReminderItem] = []
        ) {
            state = Mutex(State(lists: lists, defaultList: defaultList ?? lists.first ?? "", reminders: reminders))
        }

        /// The reminders created through ``addReminder(title:due:list:priority:)``, in order.
        public var added: [ReminderItem] { state.withLock { $0.added } }

        public func listNames() async throws -> [String] { state.withLock { $0.lists } }

        public func incompleteReminders(
            inList list: String?, dueFrom: Date?, dueTo: Date?
        ) async throws -> [ReminderItem] {
            state.withLock { state in
                state.reminders.filter { reminder in
                    if let list, reminder.listName != list { return false }
                    guard dueFrom != nil || dueTo != nil else { return true }
                    guard let due = reminder.due?.date else { return false }
                    if let dueFrom, due < dueFrom { return false }
                    if let dueTo, due >= dueTo { return false }
                    return true
                }
            }
        }

        public func addReminder(
            title: String, due: ReminderDue?, list: String?, priority: ReminderPriority
        ) async throws -> ReminderItem {
            try state.withLock { state in
                let name = list ?? state.defaultList
                guard !name.isEmpty else { throw ReminderStoreError.noDefaultList }
                guard state.lists.contains(name) else {
                    throw ReminderStoreError.unknownList(name: name, available: state.lists)
                }
                let item = ReminderItem(title: title, due: due, listName: name, priority: priority)
                state.reminders.append(item)
                state.added.append(item)
                return item
            }
        }
    }
#endif
