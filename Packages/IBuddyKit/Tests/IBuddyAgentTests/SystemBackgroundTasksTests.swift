import Foundation
import Synchronization
import Testing

@testable import IBuddyAgent

/// The claims on background time given back to the system, which kills an app that keeps one too long.
@Suite("System background tasks")
struct SystemBackgroundTasksTests {
    @Test("a claim that ends normally is given back once")
    func endsOnce() async {
        let system = FakeTimeSystem()
        let tasks = SystemBackgroundTasks(system: system)
        let token = await tasks.begin(named: "turn") {}
        await tasks.end(token)
        await tasks.end(token)
        #expect(system.ended == [1])
    }

    @Test("when the system takes the time back, the claim it handed out is the one given back")
    func expiryEndsTheRightClaim() async {
        let system = FakeTimeSystem()
        let tasks = SystemBackgroundTasks(system: system)
        let notified = Mutex(0)
        let token = await tasks.begin(named: "turn") { notified.withLock { $0 += 1 } }
        system.expire(1)
        await system.settle()
        #expect(notified.withLock { $0 } == 1)
        #expect(system.ended == [1])
        await tasks.end(token)
        #expect(system.ended == [1], "ending a claim the system already took back does nothing")
    }

    @Test("an expiry that fires before begin returns still gives the claim back")
    func expiryDuringBegin() async {
        let system = FakeTimeSystem(expiresImmediately: true)
        let tasks = SystemBackgroundTasks(system: system)
        let notified = Mutex(0)
        _ = await tasks.begin(named: "turn") { notified.withLock { $0 += 1 } }
        #expect(notified.withLock { $0 } == 1)
        #expect(system.ended == [1])
    }

    @Test("two claims are kept apart")
    func claimsAreIndependent() async {
        let system = FakeTimeSystem()
        let tasks = SystemBackgroundTasks(system: system)
        let first = await tasks.begin(named: "one") {}
        let second = await tasks.begin(named: "two") {}
        system.expire(2)
        await system.settle()
        #expect(system.ended == [2])
        await tasks.end(first)
        await tasks.end(second)
        #expect(system.ended == [2, 1])
    }
}

private final class FakeTimeSystem: BackgroundTimeSystem, Sendable {
    private struct State {
        var next = 0
        var handlers: [Int: @Sendable () -> Void] = [:]
        var ended: [Int] = []
    }
    private let state = Mutex(State())
    private let expiresImmediately: Bool

    init(expiresImmediately: Bool = false) { self.expiresImmediately = expiresImmediately }

    var ended: [Int] { state.withLock { $0.ended } }

    func begin(named _: String, expiration: @escaping @Sendable () -> Void) async -> Int {
        let id = state.withLock { state -> Int in
            state.next += 1
            state.handlers[state.next] = expiration
            return state.next
        }
        if expiresImmediately { expiration() }
        return id
    }

    func end(_ id: Int) async { state.withLock { $0.ended.append(id) } }

    func expire(_ id: Int) {
        let handler = state.withLock { $0.handlers[id] }
        handler?()
    }

    /// Lets the work the expiry handler started finish.
    func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }
}
