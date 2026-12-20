import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

/// A whole turn through the orchestrator with the Calendar plugin, a scripted model and a scripted user.
struct CalendarRun {
    let events: [TurnEvent]
    let provider: MockProvider
    let presenter: RecordingConfirmationPresenter
    let store: FakeCalendarStore

    /// What each tool call came back with, in order.
    var results: [ToolResultPayload] { provider.requests.last?.messages.compactMap(\.toolResult) ?? [] }
    var runs: [ToolRun] {
        events.compactMap { event -> ToolRun? in if case .toolFinished(let run) = event { run } else { nil } }
    }
    var finished: Bool { events.contains { if case .finished(.completed) = $0 { true } else { false } } }
}

/// One call the scripted model makes.
func call(_ name: String, _ pairs: KeyValuePairs<String, JSONValue> = [:]) -> MockResponse {
    .toolCall(name: name, arguments: args(pairs))
}

/// Runs a turn in which the model makes `calls` and then answers "Done.".
///
/// - Parameters:
///   - text: What the user says.
///   - calls: What the model does first.
///   - store: The calendar.
///   - answers: What the user answers to each confirmation, in order. After that the user approves.
///   - alwaysAllow: The tools the user always-allowed.
///   - permissions: What the user has granted.
///   - http: The network, unreachable unless the test says otherwise.
///   - beforeAnswer: Runs while the user is deciding, such as a change in the calendar.
/// - Returns: What the turn did.
/// - Throws: When the turn can't be set up.
func calendarTurn(
    _ text: String = "calendar", calls: [MockResponse], store: FakeCalendarStore = makeStore(),
    answers: [ConfirmationAnswer] = [], alwaysAllow: [String] = [],
    permissions: any PermissionsBroker = FakePermissions(statuses: [.calendar: .granted]),
    http: any HTTPClient = UnreachableHTTPClient(), beforeAnswer: (@Sendable () async -> Void)? = nil
) async throws -> CalendarRun {
    let catalog = PluginCatalog(
        registrations: [CalendarPlugin.registration(store: store)],
        makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id, permissions: permissions, http: http) })
    let suite = "ibuddy-calendar-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    let preferences = UserPreferences(defaults: defaults)
    for name in alwaysAllow {
        preferences.setAlwaysAllowed(true, for: ToolID(pluginID: CalendarPlugin.manifest.id, toolName: name))
    }
    let provider = MockProvider(responses: calls + [.text("Done.")])
    let presenter = RecordingConfirmationPresenter(answers: answers, delay: beforeAnswer)
    let orchestrator = Orchestrator(
        catalog: catalog, providers: [provider], confirmations: presenter, alwaysAllow: preferences,
        router: OfferEverythingRouter())
    var events: [TurnEvent] = []
    for try await event in await orchestrator.run(TurnRequest(messages: [.user(text)], context: toolContext())) {
        events.append(event)
    }
    return CalendarRun(events: events, provider: provider, presenter: presenter, store: store)
}
