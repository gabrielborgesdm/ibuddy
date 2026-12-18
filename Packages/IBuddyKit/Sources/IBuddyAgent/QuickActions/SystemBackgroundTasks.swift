internal import Synchronization

/// The system's own background-time calls, which ``SystemBackgroundTasks`` keeps honest.
public protocol BackgroundTimeSystem: Sendable {
    /// Asks for more time and returns the system's identifier for the claim.
    ///
    /// `expiration` is called if the system takes the time back before ``end(_:)``.
    func begin(named name: String, expiration: @escaping @Sendable () -> Void) async -> Int
    /// Gives the time back. The system ends an app that doesn't do this after an expiry.
    func end(_ id: Int) async
}

/// Hands out claims on background time and makes sure each is given back to the system exactly once.
///
/// The system doesn't say which claim expired, so each claim remembers its own identifier. An expiry that
/// arrives before the identifier is known is remembered and acted on as soon as it is.
public final class SystemBackgroundTasks: BackgroundTaskProviding {
    private final class Claim: Sendable {
        private struct State {
            var systemID: Int?
            var ended = false
            var expired = false
        }

        private let state = Mutex(State())

        /// Records the system's identifier.
        ///
        /// Returns whether the claim must be given back right away.
        func attach(_ id: Int) -> Bool {
            state.withLock { state in
                state.systemID = id
                guard state.expired, !state.ended else { return false }
                state.ended = true
                return true
            }
        }

        /// Notes that the system took the time back.
        ///
        /// Returns the identifier to give back now, if it is known.
        func expire() -> Int? {
            state.withLock { state in
                state.expired = true
                guard let id = state.systemID, !state.ended else { return nil }
                state.ended = true
                return id
            }
        }

        /// Notes that the turn is done.
        ///
        /// Returns the identifier to give back, unless that already happened.
        func finish() -> Int? {
            state.withLock { state in
                guard let id = state.systemID, !state.ended else { return nil }
                state.ended = true
                return id
            }
        }
    }

    private struct Ledger {
        var next = 0
        var claims: [Int: Claim] = [:]
    }

    private let system: any BackgroundTimeSystem
    private let ledger = Mutex(Ledger())

    /// Creates the provider over the platform's calls.
    public init(system: any BackgroundTimeSystem) { self.system = system }

    public func begin(named name: String, onExpiration: @escaping @Sendable () -> Void) async -> BackgroundTaskToken {
        let claim = Claim()
        let system = system
        let id = await system.begin(named: name) {
            onExpiration()
            // The system ends the app if this handler doesn't give the time back promptly.
            if let id = claim.expire() { Task { await system.end(id) } }
        }
        if claim.attach(id) { await system.end(id) }
        let key = ledger.withLock { ledger -> Int in
            ledger.next += 1
            ledger.claims[ledger.next] = claim
            return ledger.next
        }
        return BackgroundTaskToken(rawValue: key)
    }

    public func end(_ token: BackgroundTaskToken) async {
        guard let claim = ledger.withLock({ $0.claims.removeValue(forKey: token.rawValue) }) else { return }
        if let id = claim.finish() { await system.end(id) }
    }
}
