internal import Foundation
internal import IBuddyCore
internal import Synchronization

/// Where a turn reports what happens.
struct TurnSink: Sendable {
    private let continuation: AsyncThrowingStream<TurnEvent, any Error>.Continuation

    init(_ continuation: AsyncThrowingStream<TurnEvent, any Error>.Continuation) {
        self.continuation = continuation
    }

    func callAsFunction(_ event: TurnEvent) { continuation.yield(event) }
}

/// Lets the deadline cut the model's response short without cancelling the whole turn.
final class TurnControl: Sendable {
    private struct State {
        var expired = false
        var reading: Task<Void, any Error>?
    }

    private let state = Mutex(State())

    var isExpired: Bool { state.withLock { $0.expired } }

    func setReading(_ task: Task<Void, any Error>?) {
        state.withLock { $0.reading = task }
    }

    /// The time budget ran out: stop reading the response.
    func expire() {
        let reading = state.withLock { state -> Task<Void, any Error>? in
            state.expired = true
            return state.reading
        }
        reading?.cancel()
    }
}

/// Whether a model response has produced anything yet.
final class Progress: Sendable {
    private let didStart = Mutex(false)

    var started: Bool { didStart.withLock { $0 } }

    func markStarted() { didStart.withLock { $0 = true } }
}

/// The providers a turn has used so far, and which one is answering.
final class TurnRoute: Sendable {
    private struct State {
        var serving: ProviderID?
        var used: [any LLMProvider] = []
    }

    let configuration: RoutingConfiguration
    private let state = Mutex(State())

    init(configuration: RoutingConfiguration) {
        self.configuration = configuration
    }

    var serving: ProviderID? { state.withLock { $0.serving } }
    var usedProviders: [any LLMProvider] { state.withLock { $0.used } }

    func use(_ provider: any LLMProvider) {
        state.withLock { state in
            state.serving = provider.id
            if !state.used.contains(where: { $0.id == provider.id }) { state.used.append(provider) }
        }
    }
}
