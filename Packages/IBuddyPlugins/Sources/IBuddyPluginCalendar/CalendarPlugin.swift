public import Foundation
public import IBuddyPluginSDK

/// A calendar that can take new events, as Siri and Shortcuts are offered it.
public struct WritableCalendar: Sendable, Hashable, Identifiable {
    /// The store's identifier for it.
    public let id: String
    /// The name the model and the card use.
    ///
    /// It never shows an email address.
    public let name: String
}

/// An event that `add_event` created, read back from its card.
public struct AddedEvent: Sendable, Hashable {
    /// The opaque id.
    public let id: String
    /// The title the user approved.
    public let title: String
    /// When it starts.
    public let start: Date
    /// When it ends.
    ///
    /// For an all-day event, the start of the day after its last day.
    public let end: Date
    /// Whether it lasts all day.
    public let allDay: Bool
    /// The name of its calendar.
    public let calendar: String
    /// The identifier of its calendar, or ``CalendarPlugin/defaultCalendarID`` when the default calendar was used.
    public let calendarID: String
    /// Its alerts, in minutes before the start.
    public let alertsMinutesBefore: [Int]
}

/// Lets the assistant read, add, change and delete the user's calendar events.
///
/// It is modelled on the Reminders plugin. It never changes an event that other people are on, and it checks
/// everything that needs the calendar after the user has approved.
public struct CalendarPlugin: IBuddyPlugin {
    public static let manifest = PluginManifest(
        id: "ibuddy.calendar", name: "Calendar", version: SemanticVersion(1, 0, 0),
        summary: "Read your calendar, and add, change and delete events, meetings and appointments.",
        category: .productivity, permissions: [.calendar], dataPolicy: .unrestricted)

    private let store: any CalendarStore
    private let permissions: any PermissionsBroker
    private let defaults: DefaultCalendarCache

    /// Creates the plugin over the user's real calendars.
    public init(context: any PluginContext) {
        self.init(context: context, store: EventKitCalendarStore())
    }

    /// Creates the plugin over `store`.
    public init(context: any PluginContext, store: any CalendarStore) {
        self.init(permissions: context.permissions, store: store)
    }

    init(permissions: any PermissionsBroker, store: any CalendarStore, now: @escaping @Sendable () -> Date = Date.init)
    {
        self.store = store
        self.permissions = permissions
        self.defaults = DefaultCalendarCache(store: store, now: now)
    }

    /// A registration of the plugin over `store`, for tests, previews and evals.
    public static func registration(store: any CalendarStore) -> PluginRegistration {
        PluginRegistration(manifest: manifest) { Self(context: $0, store: store) }
    }

    public func tools() async -> [any AssistantTool] {
        let defaultCalendar = await defaults.current(permissions: permissions)
        let defaults = self.defaults
        return [
            ListEventsTool(store: store, permissions: permissions),
            AddEventTool(
                store: store, permissions: permissions, defaultCalendar: defaultCalendar,
                defaultCalendarWasWrong: { await defaults.drop() }),
            UpdateEventTool(store: store, permissions: permissions),
            DeleteEventTool(store: store, permissions: permissions),
        ]
    }

    public func renderers() -> [any ResultRenderer] { [CalendarRenderer()] }

    // MARK: For the app

    /// The calendars that can take events, by display name and identifier.
    ///
    /// It returns none unless Calendar access is already granted, and never asks for it.
    public static func writableCalendars(
        permissions: any PermissionsBroker, store: any CalendarStore = EventKitCalendarStore()
    ) async -> [WritableCalendar] {
        guard await permissions.status(of: .calendar) == .granted else { return [] }
        let calendars = (try? await store.calendars()) ?? []
        return calendars.filter(\.canTakeEvents).map { WritableCalendar(id: $0.id, name: $0.name) }
    }

    /// Text from an automation or from Siri's parse, made safe to put in a prompt or a spoken line.
    ///
    /// Hidden and direction-changing characters are removed, line breaks and control characters become spaces,
    /// and the text is cut to `limit` characters. It is the same cleaning confirmations use.
    public static func sanitized(_ text: String, limit: Int) -> String {
        String(EventText.clean(text).prefix(limit))
    }

    /// The longest title and location a Siri prompt carries, as `add_event` caps them.
    public static let titleLimit = EventText.titleLimit
    /// The longest location a Siri prompt carries.
    public static let locationLimit = EventText.locationLimit

    /// What an added event's calendar identifier is when the default calendar was used.
    public static let defaultCalendarID = "default"

    /// The event `add_event` created, read from its card.
    ///
    /// It accepts only the "added" card, and returns `nil` for a listing or a changed event.
    public static func addedEvent(in attachment: Attachment) -> AddedEvent? {
        guard attachment.kind == CalendarCardKind.name, attachment.payload["kind"]?.stringValue == "added",
            let row = attachment.payload["events"]?.arrayValue?.first,
            let id = row["id"]?.stringValue, let title = row["title"]?.stringValue,
            let start = row["start_at"]?.numberValue, let end = row["end_at"]?.numberValue
        else { return nil }
        return AddedEvent(
            id: id, title: title, start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
            allDay: row["all_day"]?.boolValue == true, calendar: row["calendar"]?.stringValue ?? "",
            calendarID: row["calendar_id"]?.stringValue ?? defaultCalendarID,
            alertsMinutesBefore: (row["alerts_minutes_before"]?.arrayValue ?? []).compactMap {
                $0.numberValue.map { Int($0) }
            })
    }
}

/// The default calendar as it was when a turn began, kept for a few minutes.
///
/// `tools()` runs on every turn, calendar or not, so the plugin doesn't read EventKit each time.
actor DefaultCalendarCache {
    private struct Entry {
        let calendar: CalendarInfo?
        let readAt: Date
    }

    static let lifetime: TimeInterval = 300

    private let store: any CalendarStore
    private let now: @Sendable () -> Date
    private var entry: Entry?

    init(store: any CalendarStore, now: @escaping @Sendable () -> Date) {
        self.store = store
        self.now = now
    }

    /// The default calendar, or `nil` when access isn't granted yet or there is none.
    ///
    /// Never asks for access.
    func current(permissions: any PermissionsBroker) async -> CalendarInfo? {
        guard await permissions.status(of: .calendar) == .granted else {
            entry = nil
            return nil
        }
        if let entry, now().timeIntervalSince(entry.readAt) <= Self.lifetime { return entry.calendar }
        let calendar = try? await store.defaultCalendar()
        entry = Entry(calendar: calendar, readAt: now())
        return calendar
    }

    /// Forgets what was read, so the next turn reads it again.
    func drop() {
        entry = nil
    }
}
