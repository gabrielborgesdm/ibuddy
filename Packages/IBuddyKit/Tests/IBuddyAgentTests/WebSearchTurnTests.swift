import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

extension [TurnEvent] {
    /// Where the first event matching `matches` is, or `nil`.
    func position(of matches: (TurnEvent) -> Bool) -> Int? { firstIndex(where: matches) }

    var raisedToUntrusted: Int? {
        position { if case .policyChanged(let policy) = $0 { policy.trust == .untrusted } else { false } }
    }

    var searchingStatus: Int? {
        position { if case .toolStatus(let status) = $0 { status == ToolStatusText.searchingWeb } else { false } }
    }

    var searchingStatusCount: Int {
        filter { if case .toolStatus(let status) = $0 { status == ToolStatusText.searchingWeb } else { false } }.count
    }

    var citations: [WebCitation] {
        compactMap { if case .citation(let citation) = $0 { citation } else { nil } }
    }

    var statusEndedCount: Int { filter { if case .toolStatusEnded = $0 { true } else { false } }.count }
}

@Suite("Web search in a turn")
struct WebSearchTurnTests {
    private func searchingProvider(_ responses: [MockResponse], id: ProviderID = "mock") -> MockProvider {
        MockProvider(
            id: id, capabilities: .mock(isOnDevice: false, supportsWebSearch: true), responses: responses)
    }

    private func alwaysAllowedReminders() throws -> UserPreferences {
        let preferences = try makeUserPreferences()
        preferences.setAlwaysAllowed(true, for: ToolID(pluginID: "test.plugin", toolName: "create_reminder"))
        return preferences
    }

    private func run(
        _ provider: MockProvider, tools: [any AssistantTool] = [], store: any AlwaysAllowStore = NoAlwaysAllow(),
        presenter: RecordingConfirmationPresenter = RecordingConfirmationPresenter(),
        messages: [ChatMessage] = [.user("What's new in iOS?")]
    ) async throws -> [TurnEvent] {
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), provider: provider, confirmations: presenter, alwaysAllow: store)
        return try await orchestrator.run(TurnRequest(messages: messages)).collectAll()
    }

    @Test(.spec("security/search-forces-confirmation"))
    func searchForcesConfirmation() async throws {
        let reminder = createReminder()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let provider = searchingProvider([
            MockResponse.search("eclipse date").followed(
                by: .toolCall(name: "create_reminder", arguments: .object([:]))),
            .text("Done."),
        ])

        let events = try await run(
            provider, tools: [reminder], store: try alwaysAllowedReminders(), presenter: presenter)

        #expect(presenter.requests.count == 1, "The confirmation is shown anyway")
        #expect(presenter.requests.first?.reason == .untrustedContent, "It says why it asks")
        #expect(reminder.calls.count == 1)
        let raised = try #require(events.raisedToUntrusted)
        let status = try #require(events.searchingStatus)
        #expect(raised < status, "The turn is untrusted before anything says it is searching")
    }

    @Test("a search the stream reports only when it ends still forces confirmation")
    func searchReportedOnlyWhenItEnds() async throws {
        let reminder = createReminder()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let provider = searchingProvider([
            MockResponse(steps: [.webSearch(.finished(query: "eclipse date"))]).followed(
                by: .toolCall(name: "create_reminder", arguments: .object([:]))),
            .text("Done."),
        ])

        let events = try await run(
            provider, tools: [reminder], store: try alwaysAllowedReminders(), presenter: presenter)

        #expect(presenter.requests.first?.reason == .untrustedContent, "The confirmation is shown anyway")
        #expect(events.raisedToUntrusted != nil, "The turn became untrusted")
    }

    @Test("a citation with no search event still makes the turn untrusted")
    func citationWithoutASearch() async throws {
        let reminder = createReminder()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let provider = searchingProvider([
            MockResponse(steps: [.text("It's 2 August 2027. "), .citation(.preview("https://nasa.gov/e", "Eclipses"))])
                .followed(by: .toolCall(name: "create_reminder", arguments: .object([:]))),
            .text("Done."),
        ])

        let events = try await run(
            provider, tools: [reminder], store: try alwaysAllowedReminders(), presenter: presenter)

        #expect(presenter.requests.first?.reason == .untrustedContent, "The confirmation is shown anyway")
        #expect(events.raisedToUntrusted != nil, "The turn became untrusted")
    }

    @Test(.spec("security/confirmation-denied-after-a-search"))
    func confirmationDeniedAfterASearch() async throws {
        let reminder = createReminder()
        let presenter = RecordingConfirmationPresenter(answers: [.deny])
        let provider = searchingProvider([
            MockResponse.search("rain tomorrow").followed(
                by: .toolCall(name: "create_reminder", arguments: .object([:]))),
            .text("Okay, I won't."),
        ])

        let events = try await run(
            provider, tools: [reminder], store: try alwaysAllowedReminders(), presenter: presenter)

        #expect(presenter.requests.first?.reason == .untrustedContent)
        #expect(reminder.calls.isEmpty, "The tool doesn't run")
        let result = try #require(provider.requests.last?.messages.compactMap(\.toolResult).first)
        #expect(result.isError)
        #expect(result.content.localizedCaseInsensitiveContains("declined"), "The model is told it was declined")
        #expect(events.text == "Okay, I won't.")
    }

    @Test(.spec("security/confirmation-granted-after-a-search"))
    func confirmationGrantedAfterASearch() async throws {
        let reminder = createReminder()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let provider = searchingProvider([
            MockResponse.search("rain tomorrow").followed(
                by: .toolCall(name: "create_reminder", arguments: .object([:]))),
            .text("Added."),
        ])

        _ = try await run(provider, tools: [reminder], store: try alwaysAllowedReminders(), presenter: presenter)

        #expect(presenter.requests.count == 1)
        #expect(presenter.requests.first?.reason == .untrustedContent)
        #expect(reminder.calls.count == 1, "The tool runs once")
    }

    @Test(.spec("security/turn-without-a-search-respects-always-allow"))
    func turnWithoutSearchRespectsAlwaysAllow() async throws {
        let reminder = createReminder()
        let presenter = RecordingConfirmationPresenter()
        let provider = searchingProvider([.toolCall(name: "create_reminder", arguments: .object([:])), .text("Done.")])

        let events = try await run(
            provider, tools: [reminder], store: try alwaysAllowedReminders(), presenter: presenter)

        #expect(provider.requests.first?.webSearch == true, "Search was offered, and not used")
        #expect(presenter.requests.isEmpty, "The tool runs without a confirmation")
        #expect(reminder.calls.count == 1)
        #expect(events.raisedToUntrusted == nil)
    }

    @Test(.spec("providers/web-search-is-not-asked-of-a-provider-without-it"))
    func notAskedOfAProviderWithoutIt() async throws {
        let onDevice = MockProvider(
            capabilities: .mock(isOnDevice: true),
            responses: [.toolCall(name: "lookup", arguments: .object([:])), .text("Done.")])

        _ = try await run(onDevice, tools: [lookup()])

        #expect(onDevice.requests.count == 2)
        #expect(onDevice.requests.allSatisfy { !$0.webSearch }, "No request asks for search")

        let searching = searchingProvider([.toolCall(name: "lookup", arguments: .object([:])), .text("Done.")])
        _ = try await run(searching, tools: [lookup()])
        #expect(searching.requests.map(\.webSearch) == [true, true], "Every request of a turn offers it")
    }

    @Test(.spec("providers/restricted-content-never-reaches-chatgpt-s-search"))
    func restrictedContentNeverReachesSearch() async throws {
        let chatGPT = searchingProvider([MockResponse.search("diary").followed(by: .text("never"))], id: "cloud")
        let local = MockProvider(
            id: "local", capabilities: .mock(isOnDevice: true), responses: [.text("From the device.")])
        let restricted = ChatMessage.user("My diary says the plan is secret").labelled(
            by: EffectivePolicy(trust: .trusted, cloudAllowed: false, restrictedBy: "test.plugin"))
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog([]), providers: [chatGPT, local],
            routing: { RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud") })

        let events = try await orchestrator.run(TurnRequest(messages: [restricted])).collectAll()

        #expect(chatGPT.requests.isEmpty, "No request is sent to OpenAI, so no search runs")
        #expect(events.outcome?.stop?.reason == .dataMustStayOnDevice)
        #expect(events.searchingStatus == nil)
    }

    @Test(
        "several searches in a row show one status, and text ends it without another event",
        .spec("chat/several-searches-in-a-row"))
    func searchesInARowAreOneStep() async throws {
        let provider = searchingProvider([.threeSearches])

        let events = try await run(provider)

        #expect(events.searchingStatusCount == 1, "Three searches in a row are one step")
        #expect(events.statusEndedCount == 0, "The answer's text replaces the status")
        #expect(events.citations.count == 2)
        #expect(events.text.hasPrefix("iOS 27.3 adds new Siri features"))
    }

    @Test("a search after the first words shows the status again, and a search that ends the response ends it")
    func searchAfterTextAndAtTheEnd() async throws {
        let afterText = try await run(searchingProvider([.sentenceThenSearch]))
        #expect(afterText.searchingStatusCount == 1)
        let firstText = try #require(afterText.position { if case .text = $0 { true } else { false } })
        #expect(firstText < (afterText.raisedToUntrusted ?? -1), "The search came after the first words")

        let silent = try await run(searchingProvider([MockResponse.search("nothing to say")]))
        #expect(silent.statusEndedCount == 1, "Nothing followed the search, so the status is ended")
    }

    @Test("citations are passed on in order, across responses")
    func citationsAcrossResponses() async throws {
        let reminder = createReminder()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        var script = MockResponse.searchCitationToolCitation
        script[0] = MockResponse(
            steps: script[0].steps.map { step in
                if case .toolCall(_, let arguments) = step {
                    .toolCall(name: "create_reminder", arguments: arguments)
                } else {
                    step
                }
            })
        let events = try await run(searchingProvider(script), tools: [reminder], presenter: presenter)

        #expect(events.citations.map(\.url.host) == ["science.nasa.gov", "www.timeanddate.com"])
        #expect(presenter.requests.count == 1, "A write after a search is confirmed even without always-allow")
    }
}
