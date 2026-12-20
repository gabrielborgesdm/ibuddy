import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

@Suite("PluginToolRouter")
struct PluginToolRouterTests {  // swiftlint:disable:this type_body_length
    private let reminders = "ibuddy.reminders"
    private let music = "ibuddy.music"

    private func manifest(_ id: String, summary: String? = nil) -> PluginManifest {
        PluginManifest(id: id, name: id, version: SemanticVersion(1, 0, 0), summary: summary ?? "Plugin \(id)")
    }

    private func names(_ tools: [CatalogTool]) -> [String] { tools.map(\.modelName) }

    private func catalog(
        enabled: @escaping @Sendable (String) -> Bool = { _ in true }, extra: [PluginRegistration] = [],
        log: any LogSink = DiscardingLogSink()
    ) -> PluginCatalog {
        let reminders = StubPlugin.registration(
            manifest(self.reminders, summary: "Read your reminders and add new ones."),
            tools: [FakeTool(name: "list_reminders"), FakeTool(name: "create_reminder")])
        let music = StubPlugin.registration(
            manifest(self.music, summary: "Play music."), tools: [FakeTool(name: "play_song")])
        return PluginCatalog(
            registrations: [reminders, music] + extra, isEnabled: enabled, log: log,
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })
    }

    private func select(
        history: [ChatMessage] = [], max: Int = 6, groups: Bool = false, catalog: PluginCatalog? = nil,
        allowed: Set<ToolID>? = nil, log: any LogSink = DiscardingLogSink()
    ) async -> ToolSelection {
        let tools = await (catalog ?? self.catalog()).tools().filter { allowed?.contains($0.toolID) ?? true }
        return await PluginToolRouter(log: log).select(
            from: tools,
            for: ToolRoutingRequest(
                history: history, maxTools: max, supportsToolGroups: groups, allowedToolIDs: allowed))
    }

    private func usedReminders(then turns: Int = 0) -> [ChatMessage] {
        let call = ToolCall(id: "c1", name: "create_reminder", arguments: .object([:]))
        var history: [ChatMessage] = [
            .user("remind me to buy bread"), .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "create_reminder", content: "{}")), .assistant("Done."),
        ]
        for index in 0..<turns { history += [.user("chat \(index)"), .assistant("reply \(index)")] }
        return history
    }

    // MARK: A provider that opens groups

    @Test("a provider with groups gets every tool, one group per plugin, and must choose first")
    func groupsForAProviderThatOpensThem() async {
        let selection = await select(groups: true)
        #expect(Set(names(selection.tools)) == ["list_reminders", "create_reminder", "play_song"])
        #expect(selection.toolUse == .chooseFirst)
        #expect(
            selection.groups == [
                ToolGroup(
                    id: reminders, name: reminders, description: "Read your reminders and add new ones.",
                    toolNames: ["list_reminders", "create_reminder"]),
                ToolGroup(id: music, name: music, description: "Play music.", toolNames: ["play_song"]),
            ])
    }

    @Test("more tools than the provider can have open are still all grouped")
    func groupsMayExceedTheMaximum() async {
        let selection = await select(max: 2, groups: true)
        #expect(selection.tools.count == 3, "Only two can be open at once, which the provider enforces")
        #expect(selection.groups.count == 2)
    }

    @Test(.spec("tool-routing/disabled-plugin-is-never-offered"))
    func disabledPluginIsNeverOffered() async {
        let selection = await select(groups: true, catalog: catalog(enabled: { $0 != "ibuddy.reminders" }))
        #expect(names(selection.tools) == ["play_song"])
        #expect(selection.groups.map(\.id) == [music], "A disabled plugin has no group and no tool")
    }

    @Test(.spec("tool-routing/no-plugin-enabled"))
    func noPluginEnabled() async {
        for groups in [true, false] {
            let selection = await select(groups: groups, catalog: catalog(enabled: { _ in false }))
            #expect(selection.tools.isEmpty)
            #expect(selection.groups.isEmpty)
            #expect(selection.toolUse == .auto)
        }
    }

    @Test(.spec("providers/groups-only-for-a-provider-that-declares-them"))
    func noGroupsForAProviderWithoutThem() async {
        let selection = await select(groups: false)
        #expect(selection.groups.isEmpty)
        #expect(selection.toolUse == .auto)
        #expect(names(selection.tools).count == 3)
    }

    // MARK: A cloud model

    @Test(.spec("tool-routing/chatgpt-gets-every-enabled-tool"))
    func cloudGetsEveryTool() async {
        let selection = await select()
        #expect(Set(names(selection.tools)) == ["list_reminders", "create_reminder", "play_song"])
        #expect(selection.toolUse == .auto)
        #expect(selection.groups.isEmpty)
    }

    @Test(.spec("tool-routing/too-many-tools-for-the-cloud-model"))
    func cloudGetsTheFixedOrderWhenTheToolsDontFit() async {
        let log = CapturingLogSink()
        let selection = await select(history: usedReminders(), max: 2, log: log)
        #expect(names(selection.tools) == ["list_reminders", "create_reminder"], "The plugin used lately comes first")
        #expect(log.messages.count == 1, "The trimmed offer is logged")
        let later = await select(max: 2)
        #expect(names(later.tools) == ["list_reminders", "create_reminder"], "Then registration order")
    }

    @Test(.spec("tool-routing/too-many-matching-plugins"))
    func tooManyPluginsKeepWholePlugins() async {
        let many = (1...3).map { index in
            StubPlugin.registration(
                manifest("extra.plugin\(index)"), tools: (1...3).map { FakeTool(name: "extra\(index)_tool\($0)") })
        }
        let selection = await select(history: usedReminders(), max: 7, catalog: catalog(extra: many))
        #expect(
            names(selection.tools)
                == [
                    "list_reminders", "create_reminder", "play_song", "extra1_tool1", "extra1_tool2", "extra1_tool3",
                ], "The plugin used lately first, then registration order, and the next plugin doesn't fit whole")
        #expect(!names(selection.tools).contains("extra2_tool1"))
    }

    @Test("a plugin that doesn't fit is skipped, and a smaller one after it still can")
    func skippedNotSplit() async {
        let narrow = await select(max: 1)
        #expect(names(narrow.tools) == ["play_song"], "Reminders needs two, so it is skipped and Music is offered")
    }

    @Test("a plugin used longer ago than three turns is no longer first")
    func recentUseExpires() async {
        #expect(names(await select(history: usedReminders(then: 3), max: 1).tools) == ["play_song"])
        #expect(
            names(await select(history: usedReminders(then: 2), max: 2).tools) == ["list_reminders", "create_reminder"])
    }

    @Test("a zero maximum offers nothing")
    func zeroMaximum() async {
        #expect(await select(max: 0, groups: true).tools.isEmpty)
    }

    @Test("the trimmed offer's log has nothing of the conversation")
    func logHasNothingOfTheConversation() async {
        let log = CapturingLogSink()
        _ = await select(history: [.user("my secret dentist visit")], max: 1, log: log)
        #expect(!log.contains("dentist"))
    }

    // MARK: A turn limited to some tools

    @Test(.spec("tool-routing/siri-s-turn-calls-add-event"))
    func limitedTurnOffersOnlyItsToolsAndRequiresACall() async {
        let allowed: Set<ToolID> = [ToolID(pluginID: reminders, toolName: "create_reminder")]
        let selection = await select(groups: true, allowed: allowed)
        #expect(names(selection.tools) == ["create_reminder"])
        #expect(selection.toolUse == .required(toolNames: ["create_reminder"]))
        #expect(selection.groups.isEmpty, "No openers and no reply")
    }

    @Test(.spec("tool-routing/siri-s-turn-with-the-calendar-plugin-turned-off"))
    func limitedTurnWithNothingEnabledRequiresNothing() async {
        let selection = await select(
            catalog: catalog(enabled: { _ in false }),
            allowed: [ToolID(pluginID: reminders, toolName: "create_reminder")])
        #expect(selection.tools.isEmpty)
        #expect(selection.toolUse == .auto)
    }

    // MARK: Wired into a turn

    private func orchestrator(
        _ provider: MockProvider, catalog: PluginCatalog? = nil
    ) -> Orchestrator {
        Orchestrator(
            catalog: catalog ?? self.catalog(), provider: provider, confirmations: RecordingConfirmationPresenter(),
            router: PluginToolRouter())
    }

    @Test("a turn asks the model to choose first, then lets it answer or call")
    func chooseFirstThenAuto() async throws {
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: true, maxTools: 6, supportsToolGroups: true),
            responses: [.toolCall(name: "list_reminders", arguments: .object([:])), .text("Nothing due.")])

        _ = try await orchestrator(provider).run(TurnRequest(messages: [.user("what's on my reminders?")])).collectAll()

        #expect(provider.requests.map(\.toolUse) == [.chooseFirst, .auto])
        #expect(provider.requests.allSatisfy { $0.toolGroups.count == 2 }, "The groups stay while the turn goes on")
    }

    @Test(.spec("tool-routing/a-resumed-turn-isn-t-required-again"))
    func resumedTurnIsNotAskedToChooseAgain() async throws {
        let call = ToolCall(id: "c1", name: "list_reminders", arguments: .object([:]))
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: true, supportsToolGroups: true), responses: [.text("Nothing due.")])

        _ = try await orchestrator(provider).run(
            TurnRequest(
                messages: [
                    .user("what's on my reminders?"), .assistant("", toolCalls: [call]),
                    .tool(ToolResultPayload(callID: "c1", name: "list_reminders", content: "[]")),
                ])
        ).collectAll()

        let request = try #require(provider.requests.first)
        #expect(request.toolUse == .auto)
        #expect(request.toolGroups.count == 2)
    }

    @Test(.spec("providers/chatgpt-isn-t-asked-to-force-a-call-or-open-plugins"))
    func aProviderWithoutGroupsGetsNeitherGroupsNorAChoice() async throws {
        let provider = MockProvider(capabilities: .mock(isOnDevice: false, maxTools: 32), responses: [.text("ok")])

        _ = try await orchestrator(provider).run(TurnRequest(messages: [.user("what's on my reminders?")])).collectAll()

        let request = try #require(provider.requests.first)
        #expect(request.toolUse == .auto)
        #expect(request.toolGroups.isEmpty)
        #expect(request.tools.count == 3, "Every tool, while they fit")
    }

    @Test("the provider's tool limit applies to what a provider without groups is offered")
    func providerLimitApplies() async throws {
        let provider = MockProvider(capabilities: .mock(isOnDevice: true, maxTools: 1), responses: [.text("ok")])

        _ = try await orchestrator(provider).run(TurnRequest(messages: [.user("play and remind")])).collectAll()

        #expect(try #require(provider.requests.first).tools.map(\.name) == ["play_song"])
    }

    @Test("a tool that wasn't offered can't be called, even if it exists")
    func unofferedToolCannotBeCalled() async throws {
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: true, maxTools: 1),
            responses: [.toolCall(name: "list_reminders", arguments: .object([:])), .text("ok")])

        let events = try await orchestrator(provider).run(
            TurnRequest(messages: [.user("what's on my reminders list?")])
        )
        .collectAll()

        #expect(events.toolRuns.first?.result.isError == true)
        #expect(events.toolRuns.first?.toolID == nil, "It was not one of the offered tools")
    }

    @Test(.spec("tool-routing/a-turn-that-moves-to-the-on-device-model-keeps-its-open-plugin"))
    func aTurnThatMovesKeepsItsOpenPlugin() async throws {
        let cloud = MockProvider(
            id: "cloud", displayName: "Cloud", capabilities: .mock(isOnDevice: false),
            responses: [.toolCall(name: "list_reminders", arguments: .object([:])), .failure(.network)])
        let local = MockProvider(
            id: "on-device", displayName: "On-device",
            capabilities: .mock(isOnDevice: true, maxTools: 6, supportsToolGroups: true),
            responses: [.text("Nothing due.")])
        let routing = RoutingConfiguration(mode: .fallbackChain, defaultProviderID: "cloud")
        let orchestrator = Orchestrator(
            catalog: catalog(), providers: [cloud, local], confirmations: RecordingConfirmationPresenter(),
            routing: { routing }, router: PluginToolRouter())

        _ = try await orchestrator.run(TurnRequest(messages: [.user("what's on my reminders?")])).collectAll()

        let request = try #require(local.requests.first)
        #expect(request.toolUse == .auto, "A tool was called after the user's message")
        #expect(request.toolGroups.count == 2, "The on-device provider is routed for itself")
        #expect(cloud.requests.first?.toolGroups.isEmpty == true)
    }

    @Test(.spec("providers/a-request-that-asks-for-no-web-search"))
    func limitedTurnAsksForNoWebSearch() async throws {
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: false, supportsWebSearch: true, supportsForcedToolCalls: true),
            responses: [.text("ok")])

        _ = try await orchestrator(provider).run(
            TurnRequest(
                messages: [.user("add milk")],
                allowedTools: [ToolID(pluginID: reminders, toolName: "create_reminder")])
        ).collectAll()

        let request = try #require(provider.requests.first)
        #expect(!request.webSearch)
        #expect(request.tools.map(\.name) == ["create_reminder"])
        #expect(request.toolUse == .required(toolNames: ["create_reminder"]))
        #expect(request.toolGroups.isEmpty)
    }

    @Test(.spec("tool-routing/the-turn-ends-after-the-choice"))
    func requiredOnlyOnTheFirstRequest() async throws {
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: true, supportsForcedToolCalls: true),
            responses: [.toolCall(name: "create_reminder", arguments: .object([:])), .text("Done.")])

        _ = try await orchestrator(provider).run(
            TurnRequest(
                messages: [.user("add milk")],
                allowedTools: [ToolID(pluginID: reminders, toolName: "create_reminder")])
        ).collectAll()

        #expect(provider.requests.map(\.toolUse) == [.required(toolNames: ["create_reminder"]), .auto])
    }
}
