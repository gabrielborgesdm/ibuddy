import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

@Suite("ConfirmationPolicy (function)")
struct ConfirmationPolicyTests {
    @Test("read tools never ask")
    func readNeverAsks() {
        for allowed in [true, false] {
            for tainted in [true, false] {
                #expect(!ConfirmationPolicy.mustConfirm(effect: .read, alwaysAllowed: allowed, turnTainted: tainted))
            }
        }
    }

    @Test("write tools ask unless always-allowed in a turn with no untrusted content")
    func writeRules() {
        #expect(ConfirmationPolicy.mustConfirm(effect: .write, alwaysAllowed: false, turnTainted: false))
        #expect(!ConfirmationPolicy.mustConfirm(effect: .write, alwaysAllowed: true, turnTainted: false))
        #expect(ConfirmationPolicy.mustConfirm(effect: .write, alwaysAllowed: true, turnTainted: true))
    }

    @Test("external sends and destructive tools always ask, whatever is stored")
    func sendAndDestructiveAlwaysAsk() {
        for effect in [ToolEffect.externalSend, .destructive] {
            #expect(ConfirmationPolicy.mustConfirm(effect: effect, alwaysAllowed: true, turnTainted: false))
        }
    }

    @Test("only write tools offer always-allow")
    func onlyWriteOffersAlwaysAllow() {
        #expect(ConfirmationPolicy.offersAlwaysAllow(for: .write))
        #expect(!ConfirmationPolicy.offersAlwaysAllow(for: .read))
        #expect(!ConfirmationPolicy.offersAlwaysAllow(for: .externalSend))
        #expect(!ConfirmationPolicy.offersAlwaysAllow(for: .destructive))
    }
}

@Suite("Confirmations")
struct ConfirmationTests {
    private let reminderArguments: JSONValue = .object([
        "title": .string("Buy milk"), "due": .string("2026-12-11"),
    ])

    private func writeTool(
        _ name: String = "create_reminder", effect: ToolEffect = .write
    ) -> FakeTool {
        FakeTool(
            name: name, parameters: .object(properties: ["title": .string(), "due": .string()], required: ["title"]),
            effect: effect, summary: "Create the reminder 'Buy milk' due 11 December"
        ) { _, _ in ToolOutput(forModel: .object(["created": .bool(true)])) }
    }

    private func run(
        _ tools: [any AssistantTool], presenter: RecordingConfirmationPresenter,
        store: any AlwaysAllowStore = NoAlwaysAllow(),
        provider: MockProvider? = nil, pluginID: String = "test.plugin"
    ) async throws -> (events: [TurnEvent], provider: MockProvider) {
        let provider =
            provider
            ?? MockProvider(responses: [
                .toolCall(name: tools[0].name, arguments: reminderArguments), .text("Done."),
            ])
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools, pluginID: pluginID), provider: provider, confirmations: presenter,
            alwaysAllow: store)
        let events = try await orchestrator.run(TurnRequest(messages: [.user("go")])).collectAll()
        return (events, provider)
    }

    // MARK: Destructive

    @Test("a destructive tool's confirmation is marked, and a write tool's is not")
    func destructiveRequestIsMarked() async throws {
        let destructive = RecordingConfirmationPresenter(answers: [.deny])
        _ = try await run([writeTool("delete_event", effect: .destructive)], presenter: destructive)
        #expect(destructive.requests.map(\.isDestructive) == [true])
        #expect(destructive.requests.first?.allowsAlwaysAllow == false)

        let write = RecordingConfirmationPresenter(answers: [.deny])
        _ = try await run([writeTool()], presenter: write)
        #expect(write.requests.map(\.isDestructive) == [false])
    }

    // MARK: Asking

    @Test(.spec("confirmations/user-approves-a-write"))
    func userApprovesAWrite() async throws {
        let tool = writeTool()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])

        let (events, _) = try await run([tool], presenter: presenter)

        #expect(tool.calls == [reminderArguments], "The tool runs once with the confirmed arguments")
        let request = try #require(presenter.requests.first)
        #expect(request.summary == "Create the reminder 'Buy milk' due 11 December")
        #expect(request.toolID == ToolID(pluginID: "test.plugin", toolName: "create_reminder"))
        #expect(request.allowsAlwaysAllow)
        #expect(events.confirmations == [request])
    }

    @Test(.spec("confirmations/user-denies-a-write"))
    func userDeniesAWrite() async throws {
        let tool = writeTool()
        let presenter = RecordingConfirmationPresenter(answers: [.deny])

        let (events, provider) = try await run([tool], presenter: presenter)

        #expect(tool.calls.isEmpty, "The tool does not run")
        let result = try #require(provider.requests.last?.messages.compactMap(\.toolResult).first)
        #expect(result.isError)
        #expect(result.content.localizedCaseInsensitiveContains("declined"), "The model is told the user declined")
        #expect(events.text == "Done.", "…and can respond accordingly")
    }

    @Test(.spec("confirmations/read-tools-run-without-confirmation"))
    func readToolsRunWithoutConfirmation() async throws {
        let tool = writeTool("lookup", effect: .read)
        let presenter = RecordingConfirmationPresenter()

        _ = try await run([tool], presenter: presenter)

        #expect(tool.calls.count == 1)
        #expect(presenter.requests.isEmpty, "The user is not asked")
    }

    @Test(.spec("confirmations/confirmation-dismissed-without-an-answer"))
    func confirmationDismissedWithoutAnAnswer() async throws {
        let tool = writeTool()
        let presenter = RecordingConfirmationPresenter(answers: [.dismissed])

        let (events, provider) = try await run([tool], presenter: presenter)

        #expect(tool.calls.isEmpty, "The tool does not run")
        #expect(provider.requests.last?.messages.compactMap(\.toolResult).first?.isError == true)
        #expect(events.outcome?.isCompleted == true)
    }

    // MARK: Always allow

    @Test(.spec("confirmations/always-allowed-write-runs-without-asking"))
    func alwaysAllowedWriteRunsWithoutAsking() async throws {
        let tool = writeTool()
        let store = try makeUserPreferences()
        store.setAlwaysAllowed(true, for: ToolID(pluginID: "test.plugin", toolName: "create_reminder"))
        let presenter = RecordingConfirmationPresenter()

        _ = try await run([tool], presenter: presenter, store: store)

        #expect(tool.calls.count == 1)
        #expect(presenter.requests.isEmpty, "No confirmation")
    }

    @Test(.spec("confirmations/revoking-always-allow"))
    func revokingAlwaysAllow() async throws {
        let id = ToolID(pluginID: "test.plugin", toolName: "create_reminder")
        let store = try makeUserPreferences()
        store.setAlwaysAllowed(true, for: id)
        store.setAlwaysAllowed(false, for: id)  // turned off in Settings
        let tool = writeTool()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])

        _ = try await run([tool], presenter: presenter, store: store)

        #expect(presenter.requests.count == 1, "The next call asks for confirmation again")
    }

    @Test(.spec("confirmations/always-allow-survives-a-tool-rename"))
    func alwaysAllowSurvivesAToolRename() async throws {
        let store = try makeUserPreferences()
        store.setAlwaysAllowed(true, for: ToolID(pluginID: "ibuddy.reminders", toolName: "add"))
        let reminders = writeTool("add")
        let tasks = writeTool("add")
        let catalog = twoPluginCatalog(reminders: reminders, tasks: tasks)
        let presenter = RecordingConfirmationPresenter(answers: [.deny])
        let provider = MockProvider(responses: [
            .toolCalls([
                ("ibuddy_reminders_add", reminderArguments), ("other_tasks_add", reminderArguments),
            ]),
            .text("Done."),
        ])
        let orchestrator = makeOrchestrator(
            catalog: catalog, provider: provider, confirmations: presenter, alwaysAllow: store)

        _ = try await orchestrator.run(TurnRequest(messages: [.user("go")])).collectAll()

        #expect(reminders.calls.count == 1, "The always-allowed tool still runs without a confirmation")
        #expect(presenter.requests.map(\.toolID) == [ToolID(pluginID: "other.tasks", toolName: "add")])
        #expect(tasks.calls.isEmpty, "…and the other plugin's tool still asks (and was denied)")
    }

    @Test(.spec("confirmations/destructive-tools-cannot-be-always-allowed"))
    func destructiveToolsCannotBeAlwaysAllowed() async throws {
        for effect in [ToolEffect.destructive, .externalSend] {
            let tool = writeTool("risky", effect: effect)
            let store = try makeUserPreferences()
            // Even a stale stored choice doesn't skip the confirmation.
            store.setAlwaysAllowed(true, for: ToolID(pluginID: "test.plugin", toolName: "risky"))
            let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: true)])

            _ = try await run([tool], presenter: presenter, store: store)

            let request = try #require(presenter.requests.first, "\(effect) asks")
            #expect(!request.allowsAlwaysAllow, "No \"always allow\" option is offered for \(effect)")
            #expect(tool.calls.count == 1, "Approving once still runs it")
            // The "always allow" in the answer is ignored for these tools.
            let stillAsks = try await run(
                [writeTool("risky", effect: effect)], presenter: RecordingConfirmationPresenter(),
                store: try makeUserPreferences())
            #expect(stillAsks.events.confirmations.count == 1)
        }
    }

    @Test("choosing always allow on a write tool remembers it")
    func choosingAlwaysAllowRemembersIt() async throws {
        let store = try makeUserPreferences()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: true)])

        _ = try await run([writeTool()], presenter: presenter, store: store)

        #expect(store.alwaysAllowedTools == [ToolID(pluginID: "test.plugin", toolName: "create_reminder")])
    }

    @Test("approving once doesn't remember anything")
    func approvingOnceRemembersNothing() async throws {
        let store = try makeUserPreferences()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])

        _ = try await run([writeTool()], presenter: presenter, store: store)

        #expect(store.alwaysAllowedTools.isEmpty)
    }

    @Test("always allow chosen for a destructive tool is not remembered")
    func alwaysAllowIgnoredForDestructive() async throws {
        let store = try makeUserPreferences()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: true)])

        _ = try await run([writeTool("wipe", effect: .destructive)], presenter: presenter, store: store)

        #expect(store.alwaysAllowedTools.isEmpty)
    }

    private func twoPluginCatalog(reminders: FakeTool, tasks: FakeTool) -> PluginCatalog {
        func manifest(_ id: String) -> PluginManifest {
            PluginManifest(id: id, name: id, version: SemanticVersion(1, 0, 0), summary: id)
        }
        return PluginCatalog(
            registrations: [
                StubPlugin.registration(manifest("ibuddy.reminders"), tools: [reminders]),
                StubPlugin.registration(manifest("other.tasks"), tools: [tasks]),
            ],
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })
    }
}

@Suite("SurfaceConfirmationPresenter")
struct SurfaceConfirmationPresenterTests {
    private let request = ConfirmationRequest(
        toolID: ToolID(pluginID: "p", toolName: "t"), summary: "Do it", allowsAlwaysAllow: true)

    @Test("it forwards to the presenter it was given")
    func forwards() async {
        let intent = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let surface = SurfaceConfirmationPresenter(intent)

        #expect(await surface.confirm(request) == .approve(alwaysAllow: false))
        #expect(intent.requests == [request])
    }

    @Test("after the turn moves to the app, confirmations go to the app")
    func switchesSurface() async {
        let intent = RecordingConfirmationPresenter(answers: [.deny])
        let app = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let surface = SurfaceConfirmationPresenter(intent)

        #expect(await surface.confirm(request) == .deny)
        surface.switchTo(app)
        #expect(await surface.confirm(request) == .approve(alwaysAllow: false))
        #expect(intent.requests.count == 1 && app.requests.count == 1)
    }
}
