public import IBuddyCore
internal import Synchronization

/// A confirmation presenter that records what it was asked and answers from a script.
public final class RecordingConfirmationPresenter: ConfirmationPresenter, Sendable {
    private struct State {
        var requests: [ConfirmationRequest] = []
        var answers: [ConfirmationAnswer]
    }

    private let state: Mutex<State>
    private let fallback: ConfirmationAnswer
    private let delay: (@Sendable () async -> Void)?

    /// Creates a presenter.
    ///
    /// - Parameters:
    ///   - answers: Answers given to the first requests, in order.
    ///   - fallback: The answer once `answers` runs out.
    ///   - delay: Awaited before every answer, to simulate a slow user or hold a turn at a confirmation.
    public init(
        answers: [ConfirmationAnswer] = [],
        fallback: ConfirmationAnswer = .approve(alwaysAllow: false),
        delay: (@Sendable () async -> Void)? = nil
    ) {
        self.state = Mutex(State(answers: answers))
        self.fallback = fallback
        self.delay = delay
    }

    public func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer {
        state.withLock { $0.requests.append(request) }
        if let delay { await delay() }
        return state.withLock { state in
            state.answers.isEmpty ? fallback : state.answers.removeFirst()
        }
    }

    /// Every request shown so far.
    public var requests: [ConfirmationRequest] { state.withLock { $0.requests } }
}
