internal import Foundation
public import IBuddyCore

/// Connects one turn's on-device session to the provider's request/response contract (design D3).
///
/// The model calls tools in the middle of generating, but the provider contract is stateless: the agent runs
/// tools between requests. So a tool call from the model is handed out as a `.toolCall` event, and the model's
/// call stays suspended here until a follow-up request with the same turn id carries the result.
actor TurnBridge {
    /// What generation produces, in order.
    enum Signal: Sendable {
        case text(String)
        case toolCall(ToolCall)
        case done
        case failed(any Error)
    }

    private var signals: [Signal] = []
    private var reader: CheckedContinuation<Signal, Never>?
    /// Calls handed out and waiting for their result.
    private var outstanding: [String: CheckedContinuation<String, any Error>] = [:]
    /// Calls the model made while another was outstanding.
    ///
    /// They go out one at a time.
    private var gate: [CheckedContinuation<Void, any Error>] = []
    private var slotTaken = false
    private var emittedText = ""
    private var generation: Task<Void, Never>?
    private var isCancelled = false

    /// Starts the model answering `prompt`.
    func start(session: any OnDeviceSession, prompt: String, images: [ImageInput] = []) {
        generation = Task {
            do {
                for try await snapshot in session.respond(to: prompt, images: images) {
                    self.ingest(snapshot)
                }
                self.push(.done)
            } catch {
                self.push(.failed(error))
            }
        }
    }

    /// Called by the model session when it wants a tool run.
    ///
    /// Suspends until the result is delivered.
    func handle(name: String, arguments: JSONValue) async throws -> String {
        if isCancelled { throw CancellationError() }
        if slotTaken {
            try await withCheckedThrowingContinuation { gate.append($0) }
        } else {
            slotTaken = true
        }
        // The id must be unique across the whole conversation, not just this turn: results from earlier turns
        // stay in the history that every follow-up request carries.
        let call = ToolCall(id: "call-\(UUID().uuidString)", name: name, arguments: arguments)
        return try await withCheckedThrowingContinuation { continuation in
            if isCancelled {
                continuation.resume(throwing: CancellationError())
                return
            }
            outstanding[call.id] = continuation
            push(.toolCall(call))
        }
    }

    /// Whether a tool call is waiting for the result of `callID`.
    func isAwaiting(_ callID: String) -> Bool { outstanding[callID] != nil }

    /// Gives a suspended call its result and lets the next held call go out.
    func deliver(_ result: String, for callID: String) {
        guard let continuation = outstanding.removeValue(forKey: callID) else { return }
        continuation.resume(returning: result)
        if gate.isEmpty {
            slotTaken = false
        } else {
            gate.removeFirst().resume()
        }
    }

    /// The next thing generation produced.
    ///
    /// Waits if nothing is ready.
    func next() async -> Signal {
        if !signals.isEmpty { return signals.removeFirst() }
        if isCancelled { return .failed(CancellationError()) }
        return await withCheckedContinuation { reader = $0 }
    }

    /// Stops generation and resumes everything suspended with a cancellation.
    func cancel() {
        isCancelled = true
        generation?.cancel()
        let pending = outstanding
        outstanding = [:]
        for continuation in pending.values { continuation.resume(throwing: CancellationError()) }
        let held = gate
        gate = []
        for continuation in held { continuation.resume(throwing: CancellationError()) }
        if let waiting = reader {
            reader = nil
            waiting.resume(returning: .failed(CancellationError()))
        }
    }

    private func ingest(_ snapshot: String) {
        // The model reports the answer so far. Only the part that is new goes out.
        let common = zip(emittedText, snapshot).prefix { $0 == $1 }.count
        guard snapshot.count > common else {
            emittedText = snapshot
            return
        }
        let fragment = String(snapshot.dropFirst(common))
        emittedText = snapshot
        push(.text(fragment))
    }

    private func push(_ signal: Signal) {
        if let waiting = reader {
            reader = nil
            waiting.resume(returning: signal)
        } else {
            signals.append(signal)
        }
    }
}
