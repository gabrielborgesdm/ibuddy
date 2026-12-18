import EventKit
import Foundation
import Testing

@testable import IBuddyPluginReminders

/// Runs against the real Reminders database, so it is off unless asked for.
///
/// Set `IBUDDY_DEVICE_TESTS=1` on a device or Mac where the test host already has full access to Reminders.
@Suite("Reminders: EventKit (device)")
struct EventKitStoreDeviceTests {
    private static let enabled =
        ProcessInfo.processInfo.environment["IBUDDY_DEVICE_TESTS"] == "1"
        && EKEventStore.authorizationStatus(for: .reminder) == .fullAccess

    @Test("a reminder that is added can be read back", .enabled(if: Self.enabled))
    func addsAndReadsBack() async throws {
        let store = EventKitReminderStore()
        let title = "IBuddy test \(UUID().uuidString)"
        let due = ReminderDue(date: Date(timeIntervalSinceNow: 3_600), hasTime: true)

        let created = try await store.addReminder(title: title, due: due, list: nil, priority: .high)
        defer { remove(created.id) }

        let found = try await store.incompleteReminders(inList: created.listName, dueFrom: nil, dueTo: nil)
        let match = try #require(found.first { $0.id == created.id })
        #expect(match.title == title)
        #expect(match.priority == .high)
        #expect(match.due?.hasTime == true)
        let lists = try await store.listNames()
        #expect(lists.contains(created.listName))
    }

    @Test("an unknown list is reported", .enabled(if: Self.enabled))
    func unknownList() async throws {
        let store = EventKitReminderStore()
        await #expect(throws: ReminderStoreError.self) {
            _ = try await store.incompleteReminders(inList: "No such list \(UUID())", dueFrom: nil, dueTo: nil)
        }
    }

    private func remove(_ identifier: String) {
        let eventStore = EKEventStore()
        if let item = eventStore.calendarItem(withIdentifier: identifier) as? EKReminder {
            try? eventStore.remove(item, commit: true)
        }
    }
}
