#if DEBUG
    public import Foundation
    public import IBuddyAgent
    internal import IBuddyCore
    public import IBuddyPluginSDK
    internal import Synchronization

    /// A turn runner that plays scripted events, for previews and tests of the screen models.
    ///
    /// Give it scripts and each turn replays the next one. With no script left, the turn stays open and the
    /// test drives it by hand with ``emit(_:)``, ``finish()`` and ``fail(_:)``.
    public final class PreviewTurnRunner: TurnRunner {
        /// One step of a script.
        public enum Step: Sendable {
            /// Sends an event.
            case event(TurnEvent)
            /// Waits.
            case pause(Duration)
            /// Ends the stream with an error.
            case fail(any Error)
        }

        private struct State {
            var scripts: [[Step]]
            var continuation: AsyncThrowingStream<TurnEvent, any Error>.Continuation?
            var inputs: [TurnInput] = []
            var resumes = 0
            var resumedProviders: [ProviderID?] = []
            var cancelled = 0
        }

        private let state: Mutex<State>

        /// Creates a runner that replays `scripts`, one per turn.
        public init(scripts: [[Step]] = []) {
            state = Mutex(State(scripts: scripts))
        }

        /// The messages sent so far.
        public var inputs: [TurnInput] { state.withLock { $0.inputs } }
        /// How many times a turn was resumed (retried).
        public var resumeCount: Int { state.withLock { $0.resumes } }
        /// The provider each resume asked for, in order (`nil` for a plain retry or hand-off).
        public var resumedProviders: [ProviderID?] { state.withLock { $0.resumedProviders } }
        /// How many turns ended because the caller went away.
        public var cancelledCount: Int { state.withLock { $0.cancelled } }

        public func run(_ input: TurnInput) -> AsyncThrowingStream<TurnEvent, any Error> {
            state.withLock { $0.inputs.append(input) }
            return start()
        }

        public func resume(
            _: UUID, surface _: Surface, deadline _: Duration?, confirmations _: (any ConfirmationPresenter)?,
            provider: ProviderID?
        ) -> AsyncThrowingStream<TurnEvent, any Error> {
            state.withLock {
                $0.resumes += 1
                $0.resumedProviders.append(provider)
            }
            return start()
        }

        /// Sends `event` on the open turn.
        public func emit(_ event: TurnEvent) {
            state.withLock { $0.continuation }?.yield(event)
        }

        /// Ends the open turn normally.
        public func finish() {
            state.withLock { $0.continuation }?.finish()
        }

        /// Ends the open turn with `error`.
        public func fail(_ error: any Error) {
            state.withLock { $0.continuation }?.finish(throwing: error)
        }

        private func start() -> AsyncThrowingStream<TurnEvent, any Error> {
            AsyncThrowingStream { continuation in
                let script = state.withLock { state -> [Step]? in
                    state.continuation = continuation
                    return state.scripts.isEmpty ? nil : state.scripts.removeFirst()
                }
                continuation.onTermination = { [weak self] termination in
                    if case .cancelled = termination { self?.state.withLock { $0.cancelled += 1 } }
                }
                guard let script else { return }
                let player = Task {
                    for step in script {
                        switch step {
                        case .event(let event): continuation.yield(event)
                        case .pause(let duration): try? await Task.sleep(for: duration)
                        case .fail(let error):
                            continuation.finish(throwing: error)
                            return
                        }
                    }
                    continuation.finish()
                }
                continuation.onTermination = { [weak self] termination in
                    if case .cancelled = termination {
                        self?.state.withLock { $0.cancelled += 1 }
                        player.cancel()
                    }
                }
            }
        }
    }
#endif
