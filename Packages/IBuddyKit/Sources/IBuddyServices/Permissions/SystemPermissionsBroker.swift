internal import IBuddyCore
public import IBuddyPluginSDK
internal import Synchronization

/// What the system says when asked to show a permission prompt.
public enum PermissionPromptResult: Sendable, Hashable {
    case granted, denied
    /// The prompt can't be shown from here, for example from a Siri request with the app closed.
    case unavailable
}

/// Talks to the operating system about permissions.
public protocol SystemPermissionAdapter: Sendable {
    /// The current status, without prompting.
    func status(of permission: SystemPermission) async -> PermissionStatus
    /// Shows the system prompt and waits for the answer.
    func requestAccess(to permission: SystemPermission) async -> PermissionPromptResult
}

/// How long a quick action waits for the user to answer a system permission prompt.
///
/// A quick action runs without the app on screen, so a prompt may never be shown or answered. The wait is
/// set for the turn that is running, and a ``SystemPermissionsBroker`` uses it in place of its own.
public enum PermissionPromptWait {
    /// The wait for the turn running on this task, or `nil` to use the broker's own.
    @TaskLocal public static var current: Duration?
}

/// Requests system permissions on behalf of plugins.
///
/// A permission that was already answered is never asked for again. When the prompt can't be shown from
/// where the turn runs, or isn't answered within `promptWait`, the result is
/// ``PermissionResult/needsForeground`` and the app takes over.
public struct SystemPermissionsBroker: PermissionsBroker {
    private let adapter: any SystemPermissionAdapter
    private let promptWait: Duration?
    private let clock: any Clock<Duration>

    /// Creates a broker over `adapter`.
    ///
    /// `promptWait` limits how long to wait for the user to answer the system prompt. `nil` waits as long as
    /// it takes, which is right inside the app.
    public init(
        adapter: any SystemPermissionAdapter, promptWait: Duration? = nil,
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.adapter = adapter
        self.promptWait = promptWait
        self.clock = clock
    }

    public func status(of permission: SystemPermission) async -> PermissionStatus {
        await adapter.status(of: permission)
    }

    public func request(_ permission: SystemPermission) async -> PermissionResult {
        switch await adapter.status(of: permission) {
        case .granted: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined:
            // The user may take a while to answer. That time doesn't count toward the turn's deadline.
            return await TurnTimeBudget.paused { await prompt(for: permission) }
        }
    }

    private func prompt(for permission: SystemPermission) async -> PermissionResult {
        guard let promptWait = PermissionPromptWait.current ?? promptWait else {
            return Self.result(of: await adapter.requestAccess(to: permission))
        }
        let adapter = adapter
        let clock = clock
        // The prompt may ignore cancellation, as EventKit's does, so the two sides race in tasks that nothing
        // joins. Whichever finishes first decides, and the loser is cancelled and left to end by itself.
        let race = FirstResult<PermissionResult>()
        let asking = Task { race.finish(Self.result(of: await adapter.requestAccess(to: permission))) }
        let timer = Task {
            do { try await clock.sleep(for: promptWait) } catch { return }
            race.finish(.needsForeground)
        }
        defer {
            asking.cancel()
            timer.cancel()
        }
        return await withTaskCancellationHandler {
            await race.value
        } onCancel: {
            race.finish(.needsForeground)
        }
    }

    private static func result(of prompt: PermissionPromptResult) -> PermissionResult {
        switch prompt {
        case .granted: .granted
        case .denied: .denied
        case .unavailable: .needsForeground
        }
    }
}

/// A value that is set once, by whoever gets there first, and awaited by one caller.
private final class FirstResult<Value: Sendable>: Sendable {
    private struct State {
        var value: Value?
        var waiter: CheckedContinuation<Value, Never>?
    }

    private let state = Mutex(State())

    /// Sets the value if nothing has yet.
    ///
    /// Later calls are ignored.
    func finish(_ value: Value) {
        let waiter = state.withLock { state -> CheckedContinuation<Value, Never>? in
            guard state.value == nil else { return nil }
            state.value = value
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume(returning: value)
    }

    /// The first value that was set, waiting for it if needed.
    var value: Value {
        get async {
            await withCheckedContinuation { continuation in
                let ready = state.withLock { state -> Value? in
                    if let value = state.value { return value }
                    state.waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(returning: ready) }
            }
        }
    }
}
