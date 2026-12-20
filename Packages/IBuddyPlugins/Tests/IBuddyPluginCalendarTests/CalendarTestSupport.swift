import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

/// Noon on Thursday 10 December 2026 in UTC.
let testNow = Date(timeIntervalSince1970: 1_796_904_000)
let utc = TimeZone(identifier: "UTC") ?? .gmt
let enUS = Locale(identifier: "en_US")

func date(_ iso: String) -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: iso) ?? .distantPast
}

func toolContext(zone: TimeZone = utc, locale: Locale = enUS) -> ToolContext {
    ToolContext(date: testNow, timeZone: zone, locale: locale)
}

/// A store with a Home calendar (the default), a Work calendar and a read-only Holidays calendar.
func makeStore(events: [StoredEvent] = [], extraCalendars: [StoredCalendar] = []) -> FakeCalendarStore {
    FakeCalendarStore(
        calendars: [
            StoredCalendar(id: "home", title: "Home"), StoredCalendar(id: "work", title: "Work"),
            StoredCalendar(id: "holidays", title: "Holidays", accountKind: .subscribed, allowsChanges: false),
        ] + extraCalendars, events: events, defaultCalendarID: "home")
}

func stored(
    _ title: String, _ start: String, _ end: String, calendar: String = "home", id: String? = nil,
    allDay: Bool = false, repeats: Bool = false, location: String? = nil, attendees: [StoredAttendee] = [],
    organizerIsCurrentUser: Bool? = nil, alerts: [Int] = []  // swiftlint:disable:this discouraged_optional_boolean
) -> StoredEvent {
    StoredEvent(
        identifier: id ?? "id-\(title)-\(start)", title: title, location: location, start: date(start), end: date(end),
        allDay: allDay, calendarID: calendar, repeats: repeats, attendees: attendees,
        organizerIsCurrentUser: organizerIsCurrentUser, alertsMinutesBefore: alerts)
}

func plugin(
    store: any CalendarStore, permissions: any PermissionsBroker = FakePermissions(statuses: [.calendar: .granted])
) -> CalendarPlugin {
    CalendarPlugin(permissions: permissions, store: store)
}

func tool(
    _ name: String, store: any CalendarStore,
    permissions: any PermissionsBroker = FakePermissions(statuses: [.calendar: .granted])
) async throws -> any AssistantTool {
    try #require(await plugin(store: store, permissions: permissions).tools().first { $0.name == name })
}

func args(_ pairs: KeyValuePairs<String, JSONValue>) -> JSONValue {
    .object(Dictionary(uniqueKeysWithValues: pairs.map { ($0.key, $0.value) }))
}

/// What an event looks like to a tool call that names it, as `list_events` gave it.
func identity(of item: EventItem, start: String? = nil) -> [String: JSONValue] {
    [
        "id": .string(item.id), "title": .string(item.title),
        "start": .string(start ?? EventDates.iso(item.start, in: utc)), "repeats": .bool(item.repeats),
        "calendar": .string(item.calendar),
    ]
}

/// The effective trust of a result, as the orchestrator computes it for `tool`.
func trust(of output: ToolOutput, from tool: any AssistantTool) -> OutputTrust {
    output.effectivePolicy(
        tool: ToolID(pluginID: CalendarPlugin.manifest.id, toolName: tool.name), declaredTrust: tool.trust,
        pluginPolicy: CalendarPlugin.manifest.dataPolicy
    ).trust
}

func jsonText(_ value: JSONValue) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return (try? encoder.encode(value)).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
}

/// A sentence without the isolate characters that wrap model text, so a test can read it.
func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
}
