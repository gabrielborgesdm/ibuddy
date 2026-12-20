import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginReminders
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginCalendar

/// Which model gets which Calendar tools, what happens to a restricted turn, and that nothing goes out.
///
/// What the on-device model chooses is the model's job, and `ibuddy-evals` measures it. These tests cover what the
/// app decides: what is offered, how it is grouped, and what is sent where.
@Suite("Calendar: routing, the cloud rule and the network")
struct RoutingScenarioTests {  // swiftlint:disable:this type_body_length
    private let calendarTools: Set<String> = ["list_events", "add_event", "update_event", "delete_event"]
    private let calendarEvent = "Secret board review"

    private func catalog(store: FakeCalendarStore? = nil, reminders: FakeReminderStore? = nil) -> PluginCatalog {
        let store = store ?? makeStore()
        let reminders = reminders ?? FakeReminderStore()
        return PluginCatalog(
            registrations: [
                RemindersPlugin.registration(store: reminders), CalendarPlugin.registration(store: store),
            ],
            makeContext: { manifest, _ in
                TestPluginContext(pluginID: manifest.id, permissions: FakePermissions(whenAsked: .grant))
            })
    }

    private func orchestrator(
        catalog: PluginCatalog, providers: [any LLMProvider],
        routing: @escaping @Sendable () -> RoutingConfiguration = { RoutingConfiguration() }
    ) -> Orchestrator {
        Orchestrator(
            catalog: catalog, providers: providers, confirmations: RecordingConfirmationPresenter(),
            routing: routing, router: PluginToolRouter())
    }

    private func finish(_ orchestrator: Orchestrator, _ prompt: String) async throws -> [TurnEvent] {
        var events: [TurnEvent] = []
        for try await event in await orchestrator.run(TurnRequest(messages: [.user(prompt)], context: toolContext())) {
            events.append(event)
        }
        return events
    }

    private func toolRuns(_ events: [TurnEvent]) -> [ToolRun] {
        events.compactMap { if case .toolFinished(let run) = $0 { run } else { nil } }
    }

    // MARK: A model that gets every tool

    @Test(.spec("calendar/calendar-request-offers-calendar-tools"))
    func calendarRequestOffersCalendarTools() async throws {
        let store = makeStore(events: [stored("Dentist", "2026-12-11T15:00:00Z", "2026-12-11T16:00:00Z")])
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: false),
            responses: [call("list_events", ["from": .string("2026-12-11")]), .text("ok")]
        )

        let events = try await finish(
            orchestrator(catalog: catalog(store: store), providers: [provider]), "what's on my calendar tomorrow?")

        let offered = Set(try #require(provider.requests.first).tools.map(\.name))
        #expect(calendarTools.isSubset(of: offered), "The four Calendar tools are available to the model")
        let run = try #require(toolRuns(events).first)
        #expect(run.call.name == "list_events")
        #expect(run.result.content.contains("Dentist"), "The call ran and the model got the event")
    }

    @Test(.spec("calendar/a-calendar-request-without-calendar-words-offers-calendar-tools"))
    func aCalendarRequestWithoutCalendarWordsOffersCalendarTools() async throws {
        let provider = MockProvider(capabilities: .mock(isOnDevice: false), responses: [.text("You're free.")])

        _ = try await finish(
            orchestrator(catalog: catalog(), providers: [provider]), "am I free Friday afternoon?")

        let offered = Set(try #require(provider.requests.first).tools.map(\.name))
        #expect(calendarTools.isSubset(of: offered), "Nothing in the message is read to decide that")
    }

    // MARK: A model that opens groups

    private func groupedProvider(_ responses: [MockResponse]) -> MockProvider {
        MockProvider(capabilities: .mock(isOnDevice: true, supportsToolGroups: true), responses: responses)
    }

    @Test(.spec("calendar/a-calendar-request-in-another-language-offers-calendar-tools"))
    func aCalendarRequestInAnotherLanguageOffersCalendarTools() async throws {
        var offers: [ChatRequest] = []
        for prompt in ["O que tá no meu calendário hoje?", "¿Tengo alguna reunión mañana?", "Habe ich morgen Termine?"]
        {
            let provider = groupedProvider([.text("ok")])
            _ = try await finish(orchestrator(catalog: catalog(), providers: [provider]), prompt)
            offers.append(try #require(provider.requests.first))
        }

        for request in offers {
            let calendar = try #require(
                request.toolGroups.first { $0.id == CalendarPlugin.manifest.id }, "Calendar is a group to open")
            #expect(Set(calendar.toolNames) == calendarTools)
            #expect(calendar.description == CalendarPlugin.manifest.summary, "The model chooses from the summary")
            #expect(request.toolUse == .chooseFirst, "The model chooses a plugin before it answers")
        }
        #expect(
            Set(offers.map { $0.toolGroups.map(\.id) }).count == 1,
            "The offer is the same in every language, because the message isn't read")
    }

    @Test(.spec("calendar/reminder-request-does-not"))
    func reminderRequestDoesNot() async throws {
        let reminders = FakeReminderStore(reminders: [
            ReminderItem(title: "Call mum", listName: "Reminders")
        ])
        let provider = groupedProvider([call("list_reminders"), .text("One reminder.")])

        let events = try await finish(
            orchestrator(catalog: catalog(reminders: reminders), providers: [provider]), "what's on my reminders?")

        let called = toolRuns(events).map(\.call.name)
        #expect(called == ["list_reminders"], "Reminders was used")
        #expect(called.allSatisfy { !calendarTools.contains($0) }, "No Calendar tool was called")
        let ids = try #require(provider.requests.first).toolGroups.map(\.id)
        #expect(ids.contains("ibuddy.reminders") && ids.contains(CalendarPlugin.manifest.id), "Both are on offer")
    }

    // MARK: ChatGPT and the cloud rule

    private func chatGPT(_ client: ScriptedHTTPClient) -> ChatGPTProvider {
        ChatGPTProvider(
            http: client, tokens: FakeAccessTokenSource(), model: { "gpt-6-luna" }, contextWindow: { _ in 272_000 },
            modelRejected: { _ in })
    }

    private func local() -> MockProvider {
        MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true), responses: [.text("never")])
    }

    private func event(_ name: String, _ fields: [String: Any]) -> [String] {
        var body = fields
        body["type"] = name
        let json = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let data = json.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        return ["event: \(name)", "data: \(data)", ""]
    }

    private var completed: [String] {
        event(
            "response.completed",
            [
                "response": [
                    "id": "id_1", "status": "completed",
                    "usage": ["input_tokens": 10, "output_tokens": 5, "total_tokens": 15],
                ]
            ])
    }

    /// A turn in which ChatGPT asks for `list_events`.
    private var callsListEvents: [String] {
        let arguments = #"{"from":"2026-12-10","to":"2026-12-11"}"#
        let item: [String: Any] = [
            "type": "function_call", "id": "id_2", "call_id": "id_3", "name": "list_events", "arguments": arguments,
        ]
        return event("response.output_item.added", ["output_index": 0, "item": item.merging(["arguments": ""]) { $1 }])
            + event("response.output_item.done", ["output_index": 0, "item": item]) + completed
    }

    /// A turn in which ChatGPT answers.
    private func answers(_ text: String) -> [String] {
        event(
            "response.output_item.added",
            ["output_index": 0, "item": ["type": "message", "id": "id_4", "role": "assistant", "content": []]])
            + event(
                "response.output_text.delta",
                ["item_id": "id_4", "output_index": 0, "content_index": 0, "delta": text])
            + completed
    }

    private func body(_ request: URLRequest) -> String {
        request.httpBody.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }

    @Test(.spec("calendar/restricted-content-keeps-calendar-results-off-the-cloud"))
    func restrictedContentKeepsCalendarResultsOffTheCloud() async throws {
        let store = makeStore(events: [stored(calendarEvent, "2026-12-10T15:00:00Z", "2026-12-10T16:00:00Z")])
        let client = ScriptedHTTPClient(replies: [.init(status: 200, lines: callsListEvents)])
        let local = local()
        let orchestrator = orchestrator(
            catalog: catalog(store: store), providers: [chatGPT(client), local],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: ProviderID.chatGPT) })
        var restricted = ChatMessage.user("My diary says I am sad. What is on my calendar today?")
        restricted.cloudAllowed = false
        restricted.restrictedBy = "test.plugin"

        var events: [TurnEvent] = []
        for try await event in await orchestrator.run(TurnRequest(messages: [restricted], context: toolContext())) {
            events.append(event)
        }

        #expect(client.requests.isEmpty, "Nothing is sent to ChatGPT, so no calendar result can be")
        let outcome = try #require(
            events.compactMap { if case .finished(let outcome) = $0 { outcome } else { nil } }.first)
        guard case .providerStopped(let stop, _) = outcome else {
            Issue.record("The turn should stop, not \(outcome)")
            return
        }
        #expect(stop.reason == .dataMustStayOnDevice)
        #expect(stop.offer?.id == "local", "It offers the on-device model")
        #expect(toolRuns(events).isEmpty, "The calendar isn't read for a model that can't be sent the result")
    }

    @Test(.spec("calendar/calendar-results-reach-chatgpt-otherwise"))
    func calendarResultsReachChatGPTOtherwise() async throws {
        let store = makeStore(events: [stored(calendarEvent, "2026-12-10T15:00:00Z", "2026-12-10T16:00:00Z")])
        let lines = [callsListEvents, answers("You have the board review at 15:00.")]
        let client = ScriptedHTTPClient { _, index in .init(status: 200, lines: lines[min(index, lines.count - 1)]) }
        let orchestrator = orchestrator(
            catalog: catalog(store: store), providers: [chatGPT(client), local()],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: ProviderID.chatGPT) })

        let events = try await finish(orchestrator, "what's on my calendar today?")

        #expect(client.requests.count == 2, "ChatGPT asked for the listing and then answered")
        guard client.requests.count == 2 else { return }
        #expect(body(client.requests[0]).contains("list_events"), "The Calendar tools were offered to ChatGPT")
        #expect(body(client.requests[1]).contains(calendarEvent), "The listing went back to ChatGPT")
        #expect(events.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined().contains("board"))
    }

    // MARK: The network

    @Test(.spec("calendar/a-turn-with-calendar-tools-sends-nothing"))
    func aTurnWithCalendarToolsSendsNothing() async throws {
        let recorder = StubNetwork.Recorder()
        let http = URLSessionHTTPClient(session: StubNetwork.session(recorder: recorder))
        let store = makeStore(events: [stored("Dentist", "2026-12-11T15:00:00Z", "2026-12-11T16:00:00Z")])
        let dentist =
            try await store.events(
                from: date("2026-12-01T00:00:00Z"), to: date("2027-01-01T00:00:00Z"), calendarID: nil
            ).first.map { identity(of: $0) } ?? [:]

        let run = try await calendarTurn(
            "do it all",
            calls: [
                call("list_events", ["from": .string("2026-12-10"), "to": .string("2026-12-12")]),
                call("add_event", ["title": .string("Lunch"), "start": .string("2026-12-12T12:00")]),
                .toolCall(
                    name: "update_event", arguments: .object(dentist.merging(["new_title": .string("Checkup")]) { $1 })),
                .toolCall(
                    name: "delete_event", arguments: .object(dentist.merging(["title": .string("Checkup")]) { $1 })),
            ], store: store, http: http)

        #expect(run.runs.count == 4, "It listed, added, changed and deleted")
        #expect(run.runs.allSatisfy { !$0.result.isError }, "Each worked: \(run.runs.map { $0.result.content })")
        #expect(recorder.requests.isEmpty, "The plugin made no network request")
    }

    // MARK: Siri and "Ask IBuddy"

    @Test(.spec("quick-actions/the-demo-phrase-after-ask-ibuddy"))
    func theWholeRequestAfterAskIBuddyReachesTheModel() async throws {
        let store = makeStore()
        let reminders = FakeReminderStore()
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: false),
            responses: [
                call(
                    "add_event",
                    [
                        "title": .string("Dentist"), "start": .string("2026-12-11T15:00"),
                        "alerts_minutes_before": .array([.number(1440)]),
                    ]), .text("Done."),
            ])

        let events = try await finish(
            orchestrator(catalog: catalog(store: store, reminders: reminders), providers: [provider]),
            "add dentist Friday 3pm to my calendar and remind me the day before")

        let offered = try #require(provider.requests.first).tools
        let add = try #require(offered.first { $0.name == "add_event" })
        #expect(String(describing: add.parameters).contains("alerts_minutes_before"), "The tool can carry the alert")
        #expect(toolRuns(events).first?.result.isError == false)
        #expect(store.storedEvents.first?.alertsMinutesBefore == [1440], "An alert a day before")
        #expect(reminders.added.isEmpty, "No reminder was created")
    }

    @Test(.spec("quick-actions/first-event-from-siri-asks-for-calendar-access"))
    func theFirstEventFromSiriAsksForAccessAndFinishesInPlace() async throws {
        let store = makeStore()
        let permissions = FakePermissions(whenAsked: .grant)
        let presenter = RecordingConfirmationPresenter()
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: false),
            responses: [
                call("add_event", ["title": .string("Dentist"), "start": .string("2026-12-11T15:00")]), .text("Done."),
            ])
        let orchestrator = Orchestrator(
            catalog: PluginCatalog(
                registrations: [CalendarPlugin.registration(store: store)],
                makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id, permissions: permissions) }),
            providers: [provider], confirmations: presenter, router: PluginToolRouter())
        let addEvent = ToolID(pluginID: CalendarPlugin.manifest.id, toolName: "add_event")

        var events: [TurnEvent] = []
        let request = TurnRequest(
            messages: [.user("Add “Dentist” to my calendar on Friday at 3:00 PM.")], context: toolContext(),
            allowedTools: [addEvent])
        for try await event in await orchestrator.run(request) { events.append(event) }

        #expect(presenter.requests.count == 1, "The user confirms in Siri")
        #expect(await permissions.requests == [.calendar], "The system prompt for Calendar access")
        #expect(store.storedEvents.map(\.title) == ["Dentist"], "The event is created after the confirmation")
        #expect(
            events.contains { if case .finished(.completed) = $0 { true } else { false } },
            "The turn finishes without handing off to the app")
    }
}
