import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent
@testable import IBuddyProviders

@Suite("Tool groups")
struct ToolGroupTests {
    private func manifest(_ id: String) -> PluginManifest {
        PluginManifest(id: id, name: id, version: SemanticVersion(1, 0, 0), summary: "Plugin \(id)")
    }

    private func catalog(_ plugins: [(String, [String])], log: any LogSink) -> PluginCatalog {
        PluginCatalog(
            registrations: plugins.map { id, tools in
                StubPlugin.registration(manifest(id), tools: tools.map { FakeTool(name: $0) })
            }, log: log,
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })
    }

    // MARK: Reserved names

    @Test(.spec("plugin-sdk/a-tool-with-a-reserved-name-is-left-out"))
    func aToolWithAReservedNameIsLeftOut() async {
        let log = CapturingLogSink()
        let catalog = catalog(
            [("test.notes", ["search_notes", "reply", "open_everything", "Open_Now"]), ("test.other", ["other"])],
            log: log)

        let first = await catalog.tools().map(\.modelName)
        _ = await catalog.tools()

        #expect(first == ["search_notes", "other"])
        #expect(log.messages.count == 3, "One error per plugin and tool, however many turns ask")
        #expect(log.messages.allSatisfy { $0.contains("test.notes") })
        #expect(log.contains("reply") && log.contains("open_everything"))
    }

    @Test("a name that is renamed after a clash never starts with open_")
    func aClashRenameIsNeverReserved() async {
        let log = CapturingLogSink()
        let catalog = catalog([("open.maps", ["search"]), ("test.web", ["search"])], log: log)

        let names = await catalog.tools().map(\.modelName)

        #expect(names == ["plugin_open_maps_search", "test_web_search"])
        #expect(names.allSatisfy { !ToolGroup.isReservedToolName($0) })
        #expect(log.messages.isEmpty)
    }

    @Test("the reserved names are reply and everything that starts with open_")
    func reservedNames() {
        for name in ["reply", "Reply", "open_calendar", "OPEN_X", "open_"] {
            #expect(ToolGroup.isReservedToolName(name), "\(name)")
        }
        for name in ["replying", "open", "opener", "list_events", "reopen_calendar"] {
            #expect(!ToolGroup.isReservedToolName(name), "\(name)")
        }
    }

    // MARK: The context budget

    private func definition(_ name: String, characters: Int) -> ToolDefinition {
        ToolDefinition(
            name: name, description: String(repeating: "x", count: characters),
            parameters: .object(properties: [:], required: [], description: nil))
    }

    private let capabilities = ProviderCapabilities(
        isOnDevice: true, contextWindowTokens: 4_096, maxTools: 2, supportsToolGroups: true,
        toolGroupOverheadCharacters: 300, openerOverheadCharacters: 90)

    private var groupedDefinitions: [ToolDefinition] {
        [
            definition("a1", characters: 100), definition("a2", characters: 700),
            definition("b1", characters: 400), definition("b2", characters: 300),
            definition("always", characters: 50),
        ]
    }

    private var groups: [ToolGroup] {
        [
            ToolGroup(id: "a", name: "Alpha", description: "The first group.", toolNames: ["a1", "a2"]),
            ToolGroup(id: "b", name: "Beta", description: "The second group.", toolNames: ["b1", "b2"]),
        ]
    }

    @Test(.spec("context-budget/grouped-tools-count-what-can-be-open"))
    func groupedToolsCountWhatCanBeOpen() {
        let estimator = ConservativeTokenEstimator()
        let budget = ToolGroupBudget(definitions: groupedDefinitions, groups: groups, capabilities: capabilities)

        let counted = budget.countedDefinitions(estimator: estimator).map(\.name)

        #expect(Set(counted) == ["always", "a2", "b1"], "The tool in no group, and the two largest grouped tools")
        #expect(counted.count == 3)
        let expectedCharacters =
            300 + 2 * 90 + "Alpha".count + "The first group.".count + "Beta".count + "The second group.".count
        #expect(budget.overheadTokens(estimator: estimator) == (expectedCharacters + 2) / 3)

        let plain = ToolGroupBudget(definitions: groupedDefinitions, groups: [], capabilities: capabilities)
        #expect(plain.countedDefinitions(estimator: estimator).count == 5, "Without groups every offered tool counts")
        #expect(plain.overheadTokens(estimator: estimator) == 0)
        #expect(
            budget.worstCaseFixedTokens(system: "Be brief.", estimator: estimator)
                < plain.worstCaseFixedTokens(system: "Be brief.", estimator: estimator)
                + budget.overheadTokens(estimator: estimator),
            "Fewer definitions count, plus the provider's own text")
    }

    @Test("the image capacity counts the same, and a worst case with no router keeps the tool limit")
    func imageCapacityCountsTheSame() {
        let estimator = ConservativeTokenEstimator()
        let grouped = ToolGroupBudget(
            definitions: groupedDefinitions, groups: groups, capabilities: capabilities, offerLimit: 2)
        let plain = ToolGroupBudget(
            definitions: groupedDefinitions, groups: [], capabilities: capabilities, offerLimit: 2)

        #expect(grouped.countedDefinitions(estimator: estimator).count == 3)
        #expect(plain.countedDefinitions(estimator: estimator).map(\.name) == ["a2", "b1"], "The two largest")
    }

    @Test("a request with groups fits a small window that holds only the tools that can be open")
    func requestFitsWhenOnlyOpenToolsCount() async throws {
        let big = (1...6).map { FakeTool(name: "tool\($0)", description: String(repeating: "y", count: 900)) }
        let catalog = PluginCatalog(
            registrations: [
                StubPlugin.registration(manifest("test.one"), tools: Array(big[0..<3])),
                StubPlugin.registration(manifest("test.two"), tools: Array(big[3..<6])),
            ], makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })
        let provider = SizedProvider(
            capabilities: .mock(isOnDevice: true, contextWindowTokens: 1_400, maxTools: 3, supportsToolGroups: true))
        let events = try await Orchestrator(
            catalog: catalog, provider: provider, confirmations: RecordingConfirmationPresenter(),
            router: PluginToolRouter()
        ).run(TurnRequest(messages: [.user("hi")])).collectAll()

        #expect(events.text == "ok", "The budget counted the three tools that can be open, not all six")
        #expect(provider.seen.withLock { $0.first?.tools.count } == 6, "All six are sent; three can be open")
    }
}

/// A provider that answers every request, whatever its size, so the agent's own fitting is what is tested.
private final class SizedProvider: LLMProvider, Sendable {
    let id: ProviderID = "sized"
    let displayName = "Sized"
    let capabilities: ProviderCapabilities
    let seen = Mutex<[ChatRequest]>([])

    init(capabilities: ProviderCapabilities) { self.capabilities = capabilities }

    func availability() async -> ProviderAvailability { .available }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error> {
        seen.withLock { $0.append(request) }
        return AsyncThrowingStream { continuation in
            continuation.yield(.text("ok"))
            continuation.yield(.finished(nil))
            continuation.finish()
        }
    }
}

// MARK: Through the Orchestrator and the on-device provider

/// An on-device session that opens Calendar, calls `list_events`, and answers, the way the real model does.
private struct OpeningFactory: OnDeviceSessionFactory {
    func makeSession(
        transcript _: OnDeviceTranscript, setup: OnDeviceToolSetup, toolHandler: @escaping OnDeviceToolHandler
    ) -> any OnDeviceSession {
        Session(rules: OnDeviceToolRules(setup), handler: toolHandler)
    }

    struct Session: OnDeviceSession {
        let rules: OnDeviceToolRules
        let handler: OnDeviceToolHandler

        func respond(to _: String) -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        var called: [String] = []
                        for name in ["open_calendar", "list_events"] {
                            switch rules.answer(name: name, called: called) {
                            case .fixed: break
                            case .agent: _ = try await handler(name, .object([:]))
                            case .unknown: break
                            }
                            called.append(name)
                        }
                        continuation.yield("You have a stand-up.")
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }
}

private struct Available: OnDeviceAvailabilitySource {
    func current() async -> OnDeviceAvailability { .available }
}

extension ToolGroupTests {
    @Test(.spec("tool-routing/an-opener-isn-t-saved"))
    func anOpenerIsNeverSavedOrConfirmed() async throws {
        let listEvents = FakeTool(name: "list_events")
        let catalog = PluginCatalog(
            registrations: [StubPlugin.registration(manifest("test.calendar"), tools: [listEvents])],
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })
        let orchestrator = Orchestrator(
            catalog: catalog,
            provider: AppleFoundationModelProvider(factory: OpeningFactory(), availabilitySource: Available()),
            confirmations: RecordingConfirmationPresenter(), router: PluginToolRouter())

        let events = try await orchestrator.run(TurnRequest(messages: [.user("what's on today?")])).collectAll()

        #expect(events.toolRuns.map(\.call.name) == ["list_events"], "The opener never reached the agent")
        #expect(listEvents.calls.count == 1)
        #expect(events.text == "You have a stand-up.")
        #expect(events.confirmations.isEmpty)
        // The conversation is recorded from these events, so an opener that isn't one is never saved or shown.
        #expect(events.toolRuns.allSatisfy { !ToolGroup.isReservedToolName($0.call.name) })
    }
}
