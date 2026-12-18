internal import EventKit
public import IBuddyPluginSDK

/// Asks the system for Reminders and Calendar access through EventKit.
///
/// Other permissions arrive with their plugins.
public struct EventKitPermissionAdapter: SystemPermissionAdapter {
    /// Creates the adapter.
    public init() {}

    public func status(of permission: SystemPermission) async -> PermissionStatus {
        guard let entity = Self.entity(for: permission) else { return .notDetermined }
        switch EKEventStore.authorizationStatus(for: entity) {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .fullAccess, .authorized: return .granted
        case .writeOnly: return permission == .calendarWriteOnly ? .granted : .denied
        @unknown default: return .denied
        }
    }

    public func requestAccess(to permission: SystemPermission) async -> PermissionPromptResult {
        let store = EKEventStore()
        do {
            let granted: Bool
            switch permission {
            case .reminders: granted = try await store.requestFullAccessToReminders()
            case .calendar: granted = try await store.requestFullAccessToEvents()
            case .calendarWriteOnly: granted = try await store.requestWriteOnlyAccessToEvents()
            default: return .unavailable
            }
            return granted ? .granted : .denied
        } catch {
            return .unavailable
        }
    }

    private static func entity(for permission: SystemPermission) -> EKEntityType? {
        switch permission {
        case .reminders: .reminder
        case .calendar, .calendarWriteOnly: .event
        default: nil
        }
    }
}
