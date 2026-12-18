public import Foundation
internal import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices
internal import Synchronization

/// Runs turns and saves them in their conversation as they happen.
///
/// A conversation has at most one running turn. Turns in different conversations run at the same time.
public final class ConversationTurnRunner: TurnRunner {
    private let store: ConversationStore
    private let orchestrator: Orchestrator
    private let running = Mutex<Set<UUID>>([])

    /// Creates a runner.
    public init(store: ConversationStore, orchestrator: Orchestrator) {
        self.store = store
        self.orchestrator = orchestrator
    }

    public func run(_ input: TurnInput) -> AsyncThrowingStream<TurnEvent, any Error> {
        start(
            Job(
                conversationID: input.conversationID, newMessage: input.text, surface: input.surface,
                deadline: input.deadline, stepLimit: input.stepLimit,
                confirmations: input.confirmations, provider: nil))
    }

    public func resume(
        _ conversationID: UUID, surface: Surface, deadline: Duration?, confirmations: (any ConfirmationPresenter)?,
        provider: ProviderID?
    ) -> AsyncThrowingStream<TurnEvent, any Error> {
        start(
            Job(
                conversationID: conversationID, newMessage: nil, surface: surface, deadline: deadline, stepLimit: 8,
                confirmations: confirmations, provider: provider))
    }

    /// Everything one turn needs to run.
    private struct Job: Sendable {
        let conversationID: UUID
        /// The user's message, or `nil` when resuming.
        let newMessage: String?
        let surface: Surface
        let deadline: Duration?
        let stepLimit: Int
        let confirmations: (any ConfirmationPresenter)?
        /// The provider a stopped turn is answered with, when resuming one.
        let provider: ProviderID?
    }

    // MARK: Starting

    private func start(_ job: Job) -> AsyncThrowingStream<TurnEvent, any Error> {
        AsyncThrowingStream { continuation in
            guard running.withLock({ $0.insert(job.conversationID).inserted }) else {
                continuation.finish(throwing: TurnError.conversationBusy)
                return
            }
            let task = Task {
                do {
                    try await self.perform(job, continuation: continuation)
                    self.release(job.conversationID)
                    continuation.finish()
                } catch {
                    self.release(job.conversationID)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { task.cancel() }
            }
        }
    }

    private func release(_ conversationID: UUID) {
        running.withLock { _ = $0.remove(conversationID) }
    }

    // MARK: Running

    private func perform(
        _ job: Job, continuation: AsyncThrowingStream<TurnEvent, any Error>.Continuation
    ) async throws {
        let conversationID = job.conversationID
        var stopMessage: UUID?
        var staysOnDevice = try await store.conversation(conversationID)?.staysOnDevice ?? false
        if let provider = job.provider {
            let stored = try await store.messages(in: conversationID)
            guard let waiting = stored.last(where: { $0.stop != nil }), waiting.stop?.retired == false else {
                throw TurnError.nothingToResume
            }
            stopMessage = waiting.id
            // Answering restricted data on-device is the user's choice to keep the conversation there.
            if waiting.providerStop?.stop.reason == .dataMustStayOnDevice,
                await orchestrator.providerStatuses().first(where: { $0.id == provider })?.isOnDevice == true
            {
                try await store.markStaysOnDevice(conversationID)
                staysOnDevice = true
            }
        }
        if job.newMessage != nil { try await store.retireStops(in: conversationID) }
        var messages = ConversationHistory.messages(
            from: try await store.messages(in: conversationID).replacingHandoffPartials(using: store))
        if let newMessage = job.newMessage {
            _ = try await store.append(NewMessage(role: .user, content: newMessage), to: conversationID)
            if let title = ConversationTitle.make(from: newMessage) {
                _ = try await store.setTitleIfMissing(conversationID, to: title)
            }
            messages.append(.user(newMessage))
        }

        var recorder = TurnRecorder(store: store, conversationID: conversationID, resumedStop: stopMessage)
        let request = TurnRequest(
            messages: messages, context: ToolContext(surface: job.surface, conversationID: conversationID),
            stepLimit: job.stepLimit, deadline: job.deadline, confirmations: job.confirmations,
            provider: job.provider, staysOnDevice: staysOnDevice)
        var finished = false
        do {
            for try await event in await orchestrator.run(request) {
                try await recorder.record(event)
                if case .finished = event { finished = true }
                continuation.yield(event)
            }
            if !finished { try await recorder.stop() }
        } catch {
            try await recorder.fail(error)
            throw error
        }
    }
}

extension [StoredMessage] {
    /// A partial answer left by a hand-off is now history: mark it stopped so it is no longer "pending".
    fileprivate func replacingHandoffPartials(using store: ConversationStore) async throws -> [StoredMessage] {
        var result = self
        for index in result.indices where result[index].status == .needsHandoff {
            try await store.update(result[index].id, with: MessageUpdate(status: .stopped))
            result[index].status = .stopped
        }
        return result
    }
}
