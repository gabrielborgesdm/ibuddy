public import Foundation
public import IBuddyCore
internal import IBuddyPluginSDK

/// Keeps a turn going in the app after a quick action ran out of time.
///
/// It asks the system for background time, continues the saved turn, and tells the user when the answer is
/// ready or when a tool needs them. When the system takes the time back, the turn stops where it is. Nothing
/// that completed is lost, because progress is saved as the turn runs.
public actor HandoffCoordinator {
    private let runner: any TurnRunner
    private let appConfirmations: any ConfirmationPresenter
    private let notifier: any HandoffNotifying
    private let background: any BackgroundTaskProviding
    private let appState: any AppStateProviding

    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var interrupted: Set<UUID> = []
    private var askedForNotifications = false

    /// Creates a coordinator.
    ///
    /// - Parameters:
    ///   - runner: Runs and saves the turns.
    ///   - appConfirmations: Asks the user in the app, which is where a handed-off turn confirms.
    ///   - notifier: Posts the local notifications.
    ///   - background: Gives the turn background time.
    ///   - appState: Says whether the user is looking at the app.
    public init(
        runner: any TurnRunner, appConfirmations: any ConfirmationPresenter, notifier: any HandoffNotifying,
        background: any BackgroundTaskProviding, appState: any AppStateProviding
    ) {
        self.runner = runner
        self.appConfirmations = appConfirmations
        self.notifier = notifier
        self.background = background
        self.appState = appState
    }

    /// Whether a handed-off turn is still running in `conversationID`.
    public func isRunning(_ conversationID: UUID) -> Bool {
        jobs[conversationID] != nil
    }

    /// Continues the turn of `conversationID` in the app, without waiting for it.
    public func handOff(_ conversationID: UUID) {
        guard jobs[conversationID] == nil else { return }
        interrupted.remove(conversationID)
        jobs[conversationID] = Task { await self.carryOn(conversationID) }
    }

    /// Returns when the handed-off turn of `conversationID` is no longer running.
    public func waitUntilFinished(_ conversationID: UUID) async {
        await jobs[conversationID]?.value
    }

    /// Makes sure the turn of `conversationID` is finished, for when the user opens the conversation.
    ///
    /// A turn that is still running is awaited. One the system stopped is continued from what was saved,
    /// without running the tools that completed again.
    public func continueInApp(_ conversationID: UUID) async {
        if let job = jobs[conversationID] {
            await job.value
        }
        guard interrupted.remove(conversationID) != nil else { return }
        do {
            for try await _ in runner.resume(conversationID, surface: .app, deadline: nil, confirmations: nil) {}
        } catch {
            // The turn's failure is saved on its message by the runner, so the conversation shows it.
        }
    }

    // MARK: Running

    private func carryOn(_ conversationID: UUID) async {
        // Time comes first: the system's prompt for notifications waits for the user and mustn't delay the claim.
        let token = await background.begin(named: "IBuddy handed-off turn") { [weak self] in
            Task { await self?.systemTookTheTimeBack(conversationID) }
        }
        Task { await self.askForNotificationsOnce() }
        let link = DeepLink.conversation(conversationID, needsAccess: nil).url
        let confirmations = HandoffConfirmations(
            base: appConfirmations, notifier: notifier, appState: appState, link: link)
        var completed = false
        do {
            for try await event in runner.resume(
                conversationID, surface: .app, deadline: nil, confirmations: confirmations)
            {
                switch event {
                case .finished(let outcome): completed = outcome.isCompleted
                default: break
                }
            }
        } catch {
            completed = false
        }
        if Task.isCancelled { interrupted.insert(conversationID) }
        await background.end(token)
        jobs[conversationID] = nil
        if completed, !(await appState.isAppActive()) {
            await notifier.notifyCompleted(opening: link)
        }
    }

    private func systemTookTheTimeBack(_ conversationID: UUID) {
        jobs[conversationID]?.cancel()
    }

    private func askForNotificationsOnce() async {
        guard !askedForNotifications else { return }
        askedForNotifications = true
        await notifier.requestAuthorization()
    }
}

/// Asks in the app, and tells the user about it first when they aren't looking at the app.
private struct HandoffConfirmations: ConfirmationPresenter {
    let base: any ConfirmationPresenter
    let notifier: any HandoffNotifying
    let appState: any AppStateProviding
    let link: URL

    func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer {
        if !(await appState.isAppActive()) {
            await notifier.notifyNeedsConfirmation(opening: link)
        }
        return await base.confirm(request)
    }
}

extension TurnOutcome {
    fileprivate var isCompleted: Bool {
        switch self {
        case .completed, .stepLimitReached: true
        case .cancelled, .needsHandoff, .providerStopped: false
        }
    }
}
