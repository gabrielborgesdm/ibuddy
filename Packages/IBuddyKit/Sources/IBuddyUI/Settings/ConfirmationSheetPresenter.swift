public import IBuddyCore
public import Observation

/// Asks the user in the app, one confirmation at a time.
///
/// The agent awaits ``confirm(_:)``. The app shows ``pending`` in a sheet and calls ``answer(_:)`` when the user
/// chooses.
@Observable @MainActor
public final class ConfirmationSheetPresenter: ConfirmationPresenter {
    /// A confirmation waiting for an answer.
    public struct Pending: Identifiable, Sendable {
        public let id: Int
        public let request: ConfirmationRequest
    }

    /// The confirmation the sheet shows, or `nil` when nothing is waiting.
    public private(set) var pending: Pending?

    private var waiting: [(pending: Pending, continuation: CheckedContinuation<ConfirmationAnswer, Never>)] = []
    private var nextID = 0

    /// Creates a presenter.
    public init() {}

    /// Records the user's choice for the confirmation that is showing, and shows the next one.
    public func answer(_ answer: ConfirmationAnswer) {
        guard let current = pending, let index = waiting.firstIndex(where: { $0.pending.id == current.id }) else {
            return
        }
        let entry = waiting.remove(at: index)
        pending = waiting.first?.pending
        entry.continuation.resume(returning: answer)
    }

    public nonisolated func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer {
        await show(request)
    }

    private func show(_ request: ConfirmationRequest) async -> ConfirmationAnswer {
        nextID += 1
        let entry = Pending(id: nextID, request: request)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiting.append((entry, continuation))
                if pending == nil { pending = entry }
            }
        } onCancel: {
            Task { @MainActor in self.dismiss(entry.id) }
        }
    }

    /// The task that was waiting went away, so the confirmation goes with it.
    private func dismiss(_ id: Int) {
        guard let index = waiting.firstIndex(where: { $0.pending.id == id }) else { return }
        let entry = waiting.remove(at: index)
        if pending?.id == id { pending = waiting.first?.pending }
        entry.continuation.resume(returning: .dismissed)
    }
}
