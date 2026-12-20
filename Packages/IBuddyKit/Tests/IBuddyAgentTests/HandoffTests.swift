import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// Turns that outlast a quick action's time budget and carry on in the app.
@Suite("Quick action hand-off", .timeLimit(.minutes(1)))
struct HandoffTests {
    private typealias Rig = QuickActionTests.Rig

    /// A response that starts answering and then takes far longer than any budget.
    private static let slowStart = MockResponse(steps: [.text("Looking into it. "), .delay(.seconds(600))])

    /// Starts an "Ask IBuddy" and lets the soft deadline pass, returning what Siri is told.
    private func askUntilHandoff(_ rig: Rig, prompt: String = "go") async -> QuickActionResult {
        let asked = rig.provider.requests.count
        let asking = Task { await rig.quickAction.ask(prompt, confirmations: RecordingConfirmationPresenter()) }
        #expect(await rig.clock.waitForSleepers(1), "The turn waits on the soft deadline")
        // The deadline passes while the slow response is read. Passing it earlier hands off before the model is
        // asked, and the turn carried on in the app would then get the slow response meant for this request.
        #expect(await eventually { rig.provider.requests.count > asked }, "The model was asked")
        rig.clock.advance(by: .seconds(20))
        return await asking.value
    }

    @Test(.spec("quick-actions/slow-turn-hands-off"))
    func slowTurnHandsOff() async throws {
        let rig = try QuickActionTests.rig(responses: [Self.slowStart, .text("Here is the rest.")])

        let result = await askUntilHandoff(rig)

        #expect(result.message.contains("Looking into it."), "The response contains the partial answer")
        #expect(result.continuation == .handoff, "…and a “Continue in IBuddy” option")
        #expect(
            DeepLink(url: try #require(result.continueURL)) == .conversation(result.conversationID, needsAccess: nil))
        let saved = try await rig.store.messages(in: result.conversationID)
        #expect(saved.last?.status != .failed)
    }

    @Test("the line about carrying on in the app has none of the model's words")
    func continuationLineIsIBuddys() async throws {
        let rig = try QuickActionTests.rig(responses: [Self.slowStart, .text("Here is the rest.")])

        let result = await askUntilHandoff(rig)

        #expect(result.message.contains("Looking into it."), "The answer is kept for the app and Shortcuts")
        let line = try #require(result.continuationLine)
        #expect(!line.contains("Looking into it."), "\(line)")
        #expect(result.spokenContinuation == line)
        #expect(result.message.hasSuffix(line), "It is the line the message ends with")

        let finished = try QuickActionTests.rig(responses: [.text("All done.")])
        let done = await finished.quickAction.ask("go", confirmations: RecordingConfirmationPresenter())
        #expect(done.continuationLine == nil && done.spokenContinuation == nil, "A turn that finishes has none")
    }

    @Test(.spec("quick-actions/continue-in-ibuddy"))
    func continueInIBuddy() async throws {
        let rig = try QuickActionTests.rig(responses: [Self.slowStart, .text("Here is the rest.")], appIsActive: true)

        let result = await askUntilHandoff(rig)
        await rig.handoff.continueInApp(result.conversationID)

        let saved = try await rig.store.messages(in: result.conversationID)
        #expect(saved.last?.content == "Here is the rest.", "The turn completes in the app")
        #expect(saved.last?.status == .complete)
        #expect(await rig.handoff.isRunning(result.conversationID) == false)
    }

    @Test(.spec("quick-actions/handoff-completes-in-background"))
    func handoffCompletesInBackground() async throws {
        let rig = try QuickActionTests.rig(responses: [Self.slowStart, .text("Here is the rest.")], appIsActive: false)

        let result = await askUntilHandoff(rig)
        await rig.handoff.waitUntilFinished(result.conversationID)

        let notification = try #require(rig.notifier.completions.first, "The user receives a local notification")
        // The notification has nowhere to carry the answer, so it can't show on a locked screen.
        #expect(
            DeepLink(url: notification.url) == .conversation(result.conversationID, needsAccess: nil),
            "Tapping it opens the conversation")
        #expect(rig.background.begun == 1)
        #expect(rig.background.ended == 1, "The system is told the work is done")
    }

    @Test("no notification is posted when the app is already open")
    func noNotificationWhileTheAppIsOpen() async throws {
        let rig = try QuickActionTests.rig(responses: [Self.slowStart, .text("Here is the rest.")], appIsActive: true)

        let result = await askUntilHandoff(rig)
        await rig.handoff.waitUntilFinished(result.conversationID)

        #expect(rig.notifier.completions.isEmpty)
    }

    @Test("notification permission is requested the first time a turn is handed off, and only then")
    func notificationPermissionIsRequestedOnce() async throws {
        let rig = try QuickActionTests.rig(
            responses: [Self.slowStart, .text("One."), Self.slowStart, .text("Two.")])

        let first = await askUntilHandoff(rig)
        await rig.handoff.waitUntilFinished(first.conversationID)
        let second = await askUntilHandoff(rig)
        await rig.handoff.waitUntilFinished(second.conversationID)

        #expect(await eventually { rig.notifier.authorizationRequests == 1 })
    }

    @Test("a notification prompt the user hasn't answered doesn't hold up the turn")
    func unansweredNotificationPromptDoesNotBlock() async throws {
        let gate = Gate()
        let rig = try QuickActionTests.rig(
            responses: [Self.slowStart, .text("Done.")],
            notifier: FakeHandoffNotifier(authorization: { await gate.wait() }))

        let result = await askUntilHandoff(rig)
        await rig.handoff.waitUntilFinished(result.conversationID)

        let saved = try await rig.store.messages(in: result.conversationID)
        #expect(saved.last?.content == "Done.")
        #expect(rig.background.begun == 1 && rig.background.ended == 1)
        await gate.open()
    }

    @Test(.spec("quick-actions/confirmation-time-does-not-count-toward-the-budget"))
    func confirmationTimeDoesNotCountTowardTheBudget() async throws {
        let write = FakeTool(name: "add_reminder", effect: .write, summary: "Create the reminder") { _, _ in
            ToolOutput(forModel: .object(["created": .bool(true)]))
        }
        let rig = try QuickActionTests.rig(
            tools: [write],
            responses: [.toolCall(name: "add_reminder", arguments: .object([:])), .text("Done.")])
        let gate = Gate()
        let entered = Mutex(false)
        let presenter = IntentConfirmationPresenter { _ in
            entered.withLock { $0 = true }
            await gate.wait()
        }

        let asking = Task { await rig.quickAction.ask("remind me", confirmations: presenter) }
        #expect(await eventually { entered.withLock { $0 } }, "The user is looking at the prompt")
        rig.clock.advance(by: .seconds(120))  // Much longer than the 20 s budget.
        await gate.open()
        let result = await asking.value

        #expect(result.continuation == nil, "The turn does not hand off because of the wait")
        #expect(write.calls.count == 1, "The tool runs")
        #expect(result.message == "Done.")
    }

    @Test(.spec("quick-actions/confirmation-needed-after-handoff"))
    func confirmationNeededAfterHandoff() async throws {
        let write = FakeTool(name: "add_reminder", effect: .write, summary: "Create the reminder “Buy milk”") { _, _ in
            ToolOutput(forModel: .object(["created": .bool(true)]))
        }
        let gate = Gate()
        let sheet = RecordingConfirmationPresenter(delay: { await gate.wait() })
        let rig = try QuickActionTests.rig(
            tools: [write],
            responses: [
                Self.slowStart, .toolCall(name: "add_reminder", arguments: .object([:])), .text("Done."),
            ], appConfirmations: sheet, appIsActive: false)

        let result = await askUntilHandoff(rig)

        #expect(
            await eventually { rig.notifier.confirmationRequests.count == 1 },
            "The user is told IBuddy needs their confirmation")
        #expect(
            rig.notifier.confirmationRequests.first.flatMap { DeepLink(url: $0.url) }
                == .conversation(result.conversationID, needsAccess: nil),
            "Tapping it opens the conversation, where the confirmation is shown")
        #expect(write.calls.isEmpty, "The tool waits")

        await gate.open()  // The user approves in the app.
        await rig.handoff.waitUntilFinished(result.conversationID)
        #expect(write.calls.count == 1, "The tool runs only after they approve")
        #expect(sheet.requests.count == 1)
    }

    @Test(.spec("quick-actions/handoff-interrupted-by-the-system"))
    func handoffInterruptedBySystem() async throws {
        let lookup = FakeTool(name: "lookup") { _, _ in ToolOutput(forModel: .string("found")) }
        let rig = try QuickActionTests.rig(
            tools: [lookup],
            responses: [
                Self.slowStart,
                .toolCall(name: "lookup", arguments: .object([:])),
                MockResponse(steps: [.text("Working on it. "), .delay(.seconds(600))]),
                .text("All done."),
            ])

        let result = await askUntilHandoff(rig)
        #expect(await eventually { lookup.calls.count == 1 && rig.provider.requests.count == 3 })
        let streaming = await eventually {
            (try? await rig.store.messages(in: result.conversationID).last?.content) == "Working on it. "
        }
        #expect(streaming, "The partial answer is saved before the system gives up")
        rig.background.expire()  // The system gives the app no more time.
        await rig.handoff.waitUntilFinished(result.conversationID)

        let interrupted = try await rig.store.messages(in: result.conversationID)
        #expect(interrupted.last?.content == "Working on it. ", "Opening the conversation shows the partial answer")
        #expect(interrupted.contains { $0.role == .tool }, "…and what already completed")
        #expect(rig.background.ended == 1)

        await rig.handoff.continueInApp(result.conversationID)

        #expect(lookup.calls.count == 1, "Continuing doesn't repeat the tool that completed")
        let saved = try await rig.store.messages(in: result.conversationID)
        #expect(saved.last?.content == "All done.")
        #expect(saved.last?.status == .complete)
    }
}

final class FakeAppState: AppStateProviding, Sendable {
    private let active: Mutex<Bool>
    init(isActive: Bool) { active = Mutex(isActive) }
    func isAppActive() async -> Bool { active.withLock { $0 } }
}

final class FakeBackgroundTasks: BackgroundTaskProviding, Sendable {
    private struct State {
        var begun = 0
        var ended = 0
        var handlers: [@Sendable () -> Void] = []
    }
    private let state = Mutex(State())

    var begun: Int { state.withLock { $0.begun } }
    var ended: Int { state.withLock { $0.ended } }

    func begin(named _: String, onExpiration: @escaping @Sendable () -> Void) async -> BackgroundTaskToken {
        state.withLock {
            $0.begun += 1
            $0.handlers.append(onExpiration)
            return BackgroundTaskToken(rawValue: $0.begun)
        }
    }

    func end(_: BackgroundTaskToken) async { state.withLock { $0.ended += 1 } }

    /// The system runs out of patience.
    func expire() {
        let handlers = state.withLock { $0.handlers }
        for handler in handlers { handler() }
    }
}

final class FakeHandoffNotifier: HandoffNotifying, Sendable {
    struct Completion: Sendable {
        let url: URL
    }
    struct ConfirmationNotice: Sendable {
        let url: URL
    }
    private struct State {
        var authorizations = 0
        var completions: [Completion] = []
        var confirmations: [ConfirmationNotice] = []
    }
    private let state = Mutex(State())
    private let authorization: @Sendable () async -> Void

    init(authorization: @escaping @Sendable () async -> Void = {}) { self.authorization = authorization }

    var authorizationRequests: Int { state.withLock { $0.authorizations } }
    var completions: [Completion] { state.withLock { $0.completions } }
    var confirmationRequests: [ConfirmationNotice] { state.withLock { $0.confirmations } }

    func requestAuthorization() async {
        state.withLock { $0.authorizations += 1 }
        await authorization()
    }

    func notifyCompleted(opening url: URL) async {
        state.withLock { $0.completions.append(Completion(url: url)) }
    }

    func notifyNeedsConfirmation(opening url: URL) async {
        state.withLock { $0.confirmations.append(ConfirmationNotice(url: url)) }
    }
}
