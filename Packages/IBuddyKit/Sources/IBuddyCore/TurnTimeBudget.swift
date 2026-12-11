/// Something that can stop the clock on a turn's time budget.
public protocol TimeBudgetPausing: Sendable {
    /// Stops counting time.
    func pause() async
    /// Starts counting again.
    func resume() async
}

/// The time budget of the turn that is running on the current task.
///
/// Anything that waits for the user, such as a confirmation or a system permission prompt, wraps the wait in
/// ``paused(_:)`` so that waiting never makes a turn run out of time.
public enum TurnTimeBudget {
    /// The budget of the running turn, if it has a deadline.
    @TaskLocal public static var current: (any TimeBudgetPausing)?

    /// Runs `body` with the turn's clock stopped.
    public static func paused<Result: Sendable>(_ body: @Sendable () async throws -> Result) async rethrows -> Result {
        guard let budget = current else { return try await body() }
        await budget.pause()
        do {
            let result = try await body()
            await budget.resume()
            return result
        } catch {
            await budget.resume()
            throw error
        }
    }
}
