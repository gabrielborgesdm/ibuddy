public import IBuddyCore

/// A turn's time budget.
protocol TurnDeadline: TimeBudgetPausing {
    /// Whether the budget is used up. It is never used up while paused.
    func isExpired() async -> Bool
    /// Returns when the budget is used up. Throws if the waiting task is cancelled.
    func waitUntilExpired() async throws
    /// Releases anything still waiting.
    func close() async
}

/// A time budget measured on an injected clock, so tests can move time by hand.
///
/// Time between ``pause()`` and ``resume()`` isn't counted. That is how the user taking a while to answer a
/// confirmation or a permission prompt never costs the turn any of its budget.
actor ClockDeadline<TimeSource: Clock<Duration>>: TurnDeadline {
    private let clock: TimeSource
    private let limit: Duration
    private let start: TimeSource.Instant
    private var pausedTotal: Duration = .zero
    private var pausedSince: TimeSource.Instant?
    private var pauseDepth = 0
    private var resumeWaiters: [CheckedContinuation<Void, Never>] = []

    init(clock: TimeSource, limit: Duration) {
        self.clock = clock
        self.limit = limit
        self.start = clock.now
    }

    func pause() {
        pauseDepth += 1
        if pauseDepth == 1 { pausedSince = clock.now }
    }

    func resume() {
        guard pauseDepth > 0 else { return }
        pauseDepth -= 1
        guard pauseDepth == 0, let since = pausedSince else { return }
        pausedTotal += since.duration(to: clock.now)
        pausedSince = nil
        releaseWaiters()
    }

    func isExpired() -> Bool {
        pausedSince == nil && remaining() <= .zero
    }

    func waitUntilExpired() async throws {
        while true {
            try Task.checkCancellation()
            if pausedSince != nil {
                await withCheckedContinuation { resumeWaiters.append($0) }
                continue
            }
            let left = remaining()
            if left <= .zero { return }
            try await clock.sleep(for: left)
        }
    }

    func close() {
        releaseWaiters()
    }

    private func remaining() -> Duration {
        let now = clock.now
        let inCurrentPause = pausedSince.map { $0.duration(to: now) } ?? .zero
        return limit - (start.duration(to: now) - pausedTotal - inCurrentPause)
    }

    private func releaseWaiters() {
        let waiting = resumeWaiters
        resumeWaiters = []
        for waiter in waiting { waiter.resume() }
    }
}
