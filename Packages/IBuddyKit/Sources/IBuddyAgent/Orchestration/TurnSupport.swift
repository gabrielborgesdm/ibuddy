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

    /// Notes the task reading the model's response, so the deadline can stop it.
    ///
    /// The deadline may pass while the request is still being prepared. A task set after that is stopped at once.
    func setReading(_ task: Task<Void, any Error>?) {
        let expired = state.withLock { state -> Bool in
            state.reading = task
            return state.expired
        }
        if expired { task?.cancel() }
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
    private let streamed = Mutex("")

    var started: Bool { didStart.withLock { $0 } }
    /// What the response has said so far.
    var text: String { streamed.withLock { $0 } }

    func markStarted() { didStart.withLock { $0 = true } }

    func append(_ fragment: String) { streamed.withLock { $0 += fragment } }
}

/// The providers a turn has used so far, and which one is answering.
final class TurnRoute: Sendable {
    private struct State {
        var serving: ProviderID?
        var used: [any LLMProvider] = []
        var announcedStayingOnDevice = false
        var announcedTruncation = false
        var selections: [ProviderID: ToolSelection] = [:]
    }

    let configuration: RoutingConfiguration
    /// The files this turn has read, so each is opened once.
    let attachments: TurnAttachments
    private let state = Mutex(State())

    init(configuration: RoutingConfiguration, attachments: TurnAttachments) {
        self.configuration = configuration
        self.attachments = attachments
    }

    var serving: ProviderID? { state.withLock { $0.serving } }
    var usedProviders: [any LLMProvider] { state.withLock { $0.used } }

    /// Records that the turn said its conversation stays on-device. `false` if it already had.
    func markAnnouncedStayingOnDevice() -> Bool {
        state.withLock { state in
            defer { state.announcedStayingOnDevice = true }
            return !state.announcedStayingOnDevice
        }
    }

    /// Records that the turn reported cut documents. `false` if it already had.
    func markAnnouncedTruncation() -> Bool {
        state.withLock { state in
            defer { state.announcedTruncation = true }
            return !state.announcedTruncation
        }
    }

    /// The tools chosen for `provider` earlier in this turn, so every request of the turn offers the same ones.
    func selection(for provider: ProviderID) -> ToolSelection? { state.withLock { $0.selections[provider] } }

    func remember(_ selection: ToolSelection, for provider: ProviderID) {
        state.withLock { $0.selections[provider] = selection }
    }

    func use(_ provider: any LLMProvider) {
        state.withLock { state in
            state.serving = provider.id
            if !state.used.contains(where: { $0.id == provider.id }) { state.used.append(provider) }
        }
    }
}
