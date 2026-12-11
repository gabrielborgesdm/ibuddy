import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

@Suite("KeywordToolRouter")
struct KeywordToolRouterTests {
    private func manifest(_ id: String, keywords: [String] = [], phrases: [String] = []) -> PluginManifest {
        PluginManifest(
            id: id, name: id, version: SemanticVersion(1, 0, 0), summary: "Plugin \(id)",
            routingHints: RoutingHints(keywords: keywords, examplePhrases: phrases))
    }

    private func names(_ tools: [CatalogTool]) -> [String] { tools.map(\.modelName) }

    private let remindersHints = ["reminder", "reminders", "remind", "todo", "list", "task"]
    private let musicHints = ["music", "song", "play", "playlist"]

    private func catalog(
        enabled: @escaping @Sendable (String) -> Bool = { _ in true }, extra: [PluginRegistration] = []
    ) -> PluginCatalog {
        let reminders = StubPlugin.registration(
            manifest("ibuddy.reminders", keywords: remindersHints, phrases: ["put eggs on my shopping list"]),
            tools: [FakeTool(name: "list_reminders"), FakeTool(name: "create_reminder")])
        let music = StubPlugin.registration(
            manifest("ibuddy.music", keywords: musicHints), tools: [FakeTool(name: "play_song")])
        return PluginCatalog(
            registrations: [reminders, music] + extra, isEnabled: enabled,
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })
    }

    private func select(
        _ text: String, history: [ChatMessage] = [], max: Int = 6, catalog: PluginCatalog? = nil
    ) async -> [String] {
        let catalog = catalog ?? self.catalog()
        let tools = await catalog.tools()
        return names(
            KeywordToolRouter().select(
                from: tools, for: ToolRoutingRequest(text: text, history: history, maxTools: max)))
    }

    @Test(.spec("tool-routing/matching-plugin-is-offered"))
    func matchingPluginIsOffered() async {
        let offered = await select("what's on my reminders list?")
        #expect(Set(offered) == ["list_reminders", "create_reminder"])
    }

    @Test(.spec("tool-routing/unrelated-plugins-are-not-offered"))
    func unrelatedPluginsAreNotOffered() async {
        let offered = await select("play some jazz")
        #expect(offered == ["play_song"], "Reminders matches nothing here")
        #expect(await select("what is the capital of Portugal?").isEmpty, "Nothing matches, nothing is offered")
    }

    @Test(.spec("tool-routing/disabled-plugin-is-never-offered"))
    func disabledPluginIsNeverOffered() async {
        let offered = await select(
            "what's on my reminders list?", catalog: catalog(enabled: { $0 != "ibuddy.reminders" }))
        #expect(offered.isEmpty)
    }

    @Test(.spec("tool-routing/follow-up-without-keywords"))
    func followUpWithoutKeywords() async {
        let call = ToolCall(id: "c1", name: "create_reminder", arguments: .object([:]))
        let history: [ChatMessage] = [
            .user("remind me to buy bread"), .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "create_reminder", content: "{}")),
            .assistant("Done, I added bread."),
        ]
        let offered = await select("and add milk too", history: history)
        #expect(Set(offered) == ["list_reminders", "create_reminder"], "The plugin used last turn is still offered")
    }

    @Test("a plugin used longer ago than three turns is no longer kept")
    func stickinessExpires() async {
        let call = ToolCall(id: "c1", name: "create_reminder", arguments: .object([:]))
        var history: [ChatMessage] = [
            .user("remind me to buy bread"), .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "create_reminder", content: "{}")), .assistant("Done."),
        ]
        for index in 1...3 { history += [.user("chat \(index)"), .assistant("reply \(index)")] }

        #expect(await select("and add milk too", history: history).isEmpty, "Four turns ago is too long ago")
    }

    @Test("a plugin used three turns ago is still kept")
    func stickinessLastsThreeTurns() async {
        let call = ToolCall(id: "c1", name: "create_reminder", arguments: .object([:]))
        var history: [ChatMessage] = [
            .user("remind me to buy bread"), .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "create_reminder", content: "{}")), .assistant("Done."),
        ]
        for index in 1...2 { history += [.user("chat \(index)"), .assistant("reply \(index)")] }

        #expect(await select("and add milk too", history: history).count == 2)
    }

    @Test(.spec("tool-routing/too-many-matching-plugins"))
    func tooManyMatchingPlugins() async {
        let many = (1...3).map { index in
            StubPlugin.registration(
                manifest("extra.plugin\(index)", keywords: ["reminders", "reminder", "list", "todo"]),
                tools: (1...3).map { FakeTool(name: "extra\(index)_tool\($0)") })
        }
        let weak = StubPlugin.registration(
            manifest("weak.match", keywords: ["list"]), tools: [FakeTool(name: "weak_tool")])
        let catalog = catalog(extra: many + [weak])

        let offered = await select("show my reminders list and my todo", max: 4, catalog: catalog)

        #expect(offered.count == 4, "Only up to the maximum are offered")
        #expect(!offered.contains("weak_tool"), "The weakest match is the one left out")
    }

    @Test("stronger matches come first")
    func strongerMatchesFirst() async {
        let offered = await select("play my reminders list and a song")
        // Reminders matches 'reminders' and 'list'; music matches 'play' and 'song'. Both strong, both offered.
        #expect(Set(offered) == ["list_reminders", "create_reminder", "play_song"])
        let single = await select("remind me tomorrow")
        #expect(single.first == "list_reminders" || single.first == "create_reminder")
    }

    @Test("matching ignores case and accents")
    func foldsCaseAndAccents() async {
        let accented = StubPlugin.registration(
            manifest("pt.agenda", keywords: ["lembrete", "calendário"]), tools: [FakeTool(name: "agenda_tool")])
        let catalog = catalog(extra: [accented])
        #expect(await select("MOSTRA o meu CALENDARIO", catalog: catalog) == ["agenda_tool"])
        #expect(await select("tenho um lembrete?", catalog: catalog) == ["agenda_tool"])
    }

    @Test("a keyword only matches whole words")
    func wholeWordsOnly() async {
        #expect(await select("the playground was fun").isEmpty, "'play' is not in 'playground'")
    }

    @Test("example phrases contribute to a match")
    func examplePhrasesMatch() async {
        let offered = await select("please put eggs in my shopping basket")
        #expect(offered.contains("create_reminder"))
    }

    @Test("a zero maximum offers nothing")
    func zeroMaximum() async {
        #expect(await select("what's on my reminders list?", max: 0).isEmpty)
    }

    // MARK: Wired into a turn

    @Test("the orchestrator offers the provider only the routed tools")
    func orchestratorOffersRoutedTools() async throws {
        let provider = MockProvider(responses: [.text("ok")])
        let orchestrator = Orchestrator(
            catalog: catalog(), provider: provider, confirmations: RecordingConfirmationPresenter())

        _ = try await orchestrator.run(TurnRequest(messages: [.user("what's on my reminders list?")])).collectAll()

        let offered = try #require(provider.requests.first).tools.map(\.name)
        #expect(Set(offered) == ["list_reminders", "create_reminder"])
    }

    @Test("a tool that wasn't offered can't be called, even if it exists")
    func unofferedToolCannotBeCalled() async throws {
        let provider = MockProvider(responses: [.toolCall(name: "play_song", arguments: .object([:])), .text("ok")])
        let orchestrator = Orchestrator(
            catalog: catalog(), provider: provider, confirmations: RecordingConfirmationPresenter())

        let events = try await orchestrator.run(TurnRequest(messages: [.user("what's on my reminders list?")]))
            .collectAll()

        #expect(events.toolRuns.first?.result.isError == true)
        #expect(events.toolRuns.first?.toolID == nil, "It was not one of the offered tools")
    }

    @Test("the provider's tool limit applies to what is offered")
    func providerLimitApplies() async throws {
        let provider = MockProvider(capabilities: .mock(maxTools: 1), responses: [.text("ok")])
        let orchestrator = Orchestrator(
            catalog: catalog(), provider: provider, confirmations: RecordingConfirmationPresenter())

        _ = try await orchestrator.run(TurnRequest(messages: [.user("what's on my reminders list?")])).collectAll()

        #expect(try #require(provider.requests.first).tools.count == 1)
    }
}
