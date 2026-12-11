import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// What an intent turn looks like from the outside: the quick-action runner over the real turn runner.
@Suite("Quick actions")
struct QuickActionTests {
    struct Rig {
        let stack: PersistenceStack
        let provider: MockProvider
        let clock: FakeClock
        let turns: ConversationTurnRunner
        let quickAction: QuickActionRunner
        let handoff: HandoffCoordinator
        let notifier: FakeHandoffNotifier
        let background: FakeBackgroundTasks
        let appState: FakeAppState
        let appConfirmations: any ConfirmationPresenter
        var store: ConversationStore { stack.conversations }
    }

    static func rig(
        tools: [any AssistantTool] = [], responses: [MockResponse],
        availability: ProviderAvailability = .available,
        appConfirmations: any ConfirmationPresenter = RecordingConfirmationPresenter(),
        appIsActive: Bool = false, notifier: FakeHandoffNotifier = FakeHandoffNotifier()
    ) throws -> Rig {
        let stack = try PersistenceStack(storeURL: nil)
        let provider = MockProvider(availability: availability, responses: responses)
        let clock = FakeClock()
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), provider: provider, confirmations: RecordingConfirmationPresenter(),
            clock: clock)
        let turns = ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator)
        let background = FakeBackgroundTasks()
        let appState = FakeAppState(isActive: appIsActive)
        let handoff = HandoffCoordinator(
            runner: turns, appConfirmations: appConfirmations, notifier: notifier, background: background,
            appState: appState)
        return Rig(
            stack: stack, provider: provider, clock: clock, turns: turns,
            quickAction: QuickActionRunner(
                store: stack.conversations, runner: turns, handoff: handoff, softDeadline: .seconds(20)),
            handoff: handoff, notifier: notifier, background: background, appState: appState,
            appConfirmations: appConfirmations)
    }

    /// A confirmation that the user answers with `approve`, recording what was asked.
    private func siri(approving approve: Bool) -> (IntentConfirmationPresenter, Asked) {
        let asked = Asked()
        let presenter = IntentConfirmationPresenter { request in
            asked.record(request.summary)
            if !approve { throw ConfirmationDeclined() }
        }
        return (presenter, asked)
    }

    private struct ConfirmationDeclined: Error {}

    private func createReminder(summary: String = "Create the reminder “Buy milk”") -> FakeTool {
        FakeTool(name: "add_reminder", effect: .write, summary: summary) { _, _ in
            ToolOutput(forModel: .object(["created": .bool(true)]))
        }
    }

    // MARK: Asking

    @Test(.spec("quick-actions/ask-from-siri"))
    func askFromSiri() async throws {
        let seenSurface = Mutex<Surface?>(nil)
        let lookup = FakeTool(name: "list_reminders") { _, context in
            seenSurface.withLock { $0 = context.surface }
            return ToolOutput(forModel: .string("Buy milk, call Ana"))
        }
        let rig = try Self.rig(
            tools: [lookup],
            responses: [
                .toolCall(name: "list_reminders", arguments: .object([:])), .text("You have two reminders."),
            ])

        let result = await rig.quickAction.ask(
            "what's on my reminders", confirmations: RecordingConfirmationPresenter())

        #expect(result.message == "You have two reminders.", "Siri speaks the assistant's answer")
        #expect(result.continuation == nil)
        #expect(!result.wasStopped)
        #expect(seenSurface.withLock { $0 } == .quickAction, "The turn runs as a quick action, without the app")
    }

    @Test(.spec("quick-actions/ask-from-shortcuts-with-a-prompt"))
    func askFromShortcutsWithAPrompt() async throws {
        let rig = try Self.rig(responses: [.text("Paris.")])

        let result = await rig.quickAction.ask(
            "What is the capital of France?", confirmations: RecordingConfirmationPresenter())

        #expect(result.message == "Paris.", "The shortcut receives the answer text as its output")
        let sent = try #require(rig.provider.requests.last).messages.last
        #expect(sent?.content == "What is the capital of France?", "The prompt reaches the model unchanged")
    }

    @Test(.spec("quick-actions/ask-when-no-provider-is-available"))
    func askWhenNoProviderIsAvailable() async throws {
        let rig = try Self.rig(responses: [], availability: .unavailable(.turnedOffByUser))

        let result = await rig.quickAction.ask("hello", confirmations: RecordingConfirmationPresenter())

        #expect(result.message.contains(UnavailableReason.turnedOffByUser.userMessage), "It explains why")
        #expect(result.message.localizedCaseInsensitiveContains("open IBuddy"), "…and suggests opening the app")
        #expect(result.continuation == .openApp)
    }

    @Test(.spec("quick-actions/siri-dismissed-mid-turn"))
    func siriDismissedMidTurn() async throws {
        let write = createReminder()
        let rig = try Self.rig(
            tools: [write],
            responses: [
                MockResponse(steps: [.text("Let me think. "), .delay(.seconds(600))]),
                .toolCall(name: "add_reminder", arguments: .object([:])),
            ])
        let (presenter, asked) = siri(approving: true)

        let task = Task { await rig.quickAction.ask("remind me to buy milk", confirmations: presenter) }
        #expect(await eventually { rig.provider.requests.count == 1 }, "The turn is running")
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()  // Siri was dismissed.
        let result = await task.value
        #expect(result.wasStopped)

        let id = result.conversationID
        #expect(
            await eventually { (try? await rig.store.messages(in: id))?.last?.status == .stopped },
            "The exchange is saved, marked as stopped")
        let conversation = try await rig.store.messages(in: id)
        #expect(conversation.first?.content == "remind me to buy milk")
        #expect(write.calls.isEmpty, "No pending tool runs")
        #expect(asked.all.isEmpty, "Nothing was asked")
    }

    // MARK: Confirmations

    @Test(.spec("quick-actions/add-reminder-from-siri"))
    func addReminderFromSiri() async throws {
        let write = createReminder()
        let rig = try Self.rig(
            tools: [write],
            responses: [
                .toolCall(name: "add_reminder", arguments: .object([:])), .text("Done. I added “Buy milk”."),
            ])
        let (presenter, asked) = siri(approving: true)

        let result = await rig.quickAction.ask("remind me to buy milk", confirmations: presenter)

        #expect(
            asked.all == ["Create the reminder “Buy milk”"], "The system prompt is shown with the summary")
        #expect(write.calls.count == 1, "The reminder is created")
        #expect(result.message == "Done. I added “Buy milk”.", "Siri confirms it")
    }

    @Test(.spec("quick-actions/deny-from-siri"))
    func denyFromSiri() async throws {
        let write = createReminder()
        let rig = try Self.rig(
            tools: [write],
            responses: [
                .toolCall(name: "add_reminder", arguments: .object([:])), .text("Okay, I didn't create it."),
            ])
        let (presenter, _) = siri(approving: false)

        let result = await rig.quickAction.ask("remind me to buy milk", confirmations: presenter)

        #expect(write.calls.isEmpty, "Nothing is created")
        #expect(result.message == "Okay, I didn't create it.", "The response says so")
    }

    @Test("a denial the model doesn't mention is still said out loud")
    func denialIsAlwaysSaid() async throws {
        let write = createReminder()
        let rig = try Self.rig(
            tools: [write], responses: [.toolCall(name: "add_reminder", arguments: .object([:])), .text("")])
        let (presenter, _) = siri(approving: false)

        let result = await rig.quickAction.ask("remind me to buy milk", confirmations: presenter)

        #expect(write.calls.isEmpty)
        #expect(!result.message.isEmpty, "Siri never answers with silence")
        #expect(result.message.localizedCaseInsensitiveContains("didn't"))
    }

    @Test(.spec("confirmations/confirm-from-siri"))
    func confirmFromSiri() async throws {
        let write = createReminder()
        let rig = try Self.rig(
            tools: [write],
            responses: [
                .toolCall(name: "add_reminder", arguments: .object([:])), .text("Done."),
                .toolCall(name: "add_reminder", arguments: .object([:])), .text("Okay."),
            ])

        let (approve, approved) = siri(approving: true)
        _ = await rig.quickAction.ask("one", confirmations: approve)
        #expect(approved.all.count == 1, "The system confirmation is shown")
        #expect(write.calls.count == 1, "…and the tool runs because the user approved")

        let (deny, denied) = siri(approving: false)
        _ = await rig.quickAction.ask("two", confirmations: deny)
        #expect(denied.all.count == 1)
        #expect(write.calls.count == 1, "The tool runs only if the user approves")
    }

    @Test(.spec("quick-actions/siri-exchange-appears-in-history"))
    func siriExchangeAppearsInHistory() async throws {
        let rig = try Self.rig(responses: [.text("It is sunny.")])

        let result = await rig.quickAction.ask("how is the weather", confirmations: RecordingConfirmationPresenter())

        let conversations = try await rig.store.conversations(in: Project.generalID)
        #expect(conversations.map(\.id) == [result.conversationID], "A conversation in General")
        let saved = try await rig.store.messages(in: result.conversationID)
        #expect(saved.map(\.content) == ["how is the weather", "It is sunny."])
        #expect(conversations.first?.title?.isEmpty == false, "It has a title in the history list")
    }
}

/// The summaries a presenter was asked about.
final class Asked: Sendable {
    private let items = Mutex<[String]>([])

    func record(_ summary: String) { items.withLock { $0.append(summary) } }

    var all: [String] { items.withLock { $0 } }
}

/// Waits until `condition` holds, up to five seconds.
func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<500 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

/// The operating system's permission prompt, scripted.
final class ScriptedPermissionAdapter: SystemPermissionAdapter, Sendable {
    enum Behavior: Sendable { case granted, cannotShow, neverAnswered }

    private let behavior: Behavior
    private let asked = Mutex<[SystemPermission]>([])

    init(whenAsked behavior: Behavior) { self.behavior = behavior }

    var requests: [SystemPermission] { asked.withLock { $0 } }

    func status(of _: SystemPermission) async -> PermissionStatus { .notDetermined }

    func requestAccess(to permission: SystemPermission) async -> PermissionPromptResult {
        asked.withLock { $0.append(permission) }
        switch behavior {
        case .granted: return .granted
        case .cannotShow: return .unavailable
        case .neverAnswered:
            while !Task.isCancelled { await Task.yield() }
            return .unavailable
        }
    }
}
