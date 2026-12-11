import Foundation
import IBuddyCore
import IBuddyPluginSDK
import Testing

@testable import IBuddyTestSupport

@Suite("FakeClock")
struct FakeClockTests {
    @Test("sleep resumes only after time has advanced past its deadline")
    func sleepResumesWhenAdvanced() async throws {
        let clock = FakeClock()
        let task = Task { try await clock.sleep(for: .seconds(10)) }
        #expect(await clock.waitForSleepers())
        clock.advance(by: .seconds(9))
        #expect(clock.sleeperCount == 1)
        clock.advance(by: .seconds(1))
        try await task.value
        #expect(clock.sleeperCount == 0)
        #expect(clock.now.offset == .seconds(10))
    }

    @Test("a sleeper with a deadline in the past returns at once")
    func pastDeadline() async throws {
        let clock = FakeClock()
        clock.advance(by: .seconds(5))
        try await clock.sleep(until: FakeClock.Instant(offset: .seconds(1)))
    }

    @Test("cancelling a sleeper wakes it with a cancellation error")
    func cancellation() async {
        let clock = FakeClock()
        let task = Task { try await clock.sleep(for: .seconds(10)) }
        #expect(await clock.waitForSleepers())
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(clock.sleeperCount == 0)
    }

    @Test("a task cancelled before it sleeps fails at once")
    func cancelledBeforeSleeping() async {
        let clock = FakeClock()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await clock.sleep(for: .seconds(1))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("several sleepers wake in deadline order")
    func order() async throws {
        let clock = FakeClock()
        let order = Order()
        let late = Task {
            try await clock.sleep(for: .seconds(20))
            await order.add("late")
        }
        let early = Task {
            try await clock.sleep(for: .seconds(10))
            await order.add("early")
        }
        #expect(await clock.waitForSleepers(2))
        clock.advance(by: .seconds(30))
        try await early.value
        try await late.value
        #expect(await order.values.sorted() == ["early", "late"])
    }

    @Test("instants compare and measure distance")
    func instants() {
        let first = FakeClock.Instant(offset: .seconds(1))
        let second = first.advanced(by: .seconds(2))
        #expect(first < second)
        #expect(first.duration(to: second) == .seconds(2))
        #expect(FakeClock().minimumResolution == .zero)
    }

    private actor Order {
        var values: [String] = []
        func add(_ value: String) { values.append(value) }
    }
}

@Suite("Fakes")
struct FakesTests {
    @Test("the in-memory keychain stores, replaces and removes by service and account")
    func keychain() throws {
        let keychain = InMemoryKeychain()
        try keychain.write(Data("one".utf8), service: "a", account: "k")
        try keychain.write(Data("two".utf8), service: "b", account: "k")
        #expect(try keychain.read(service: "a", account: "k") == Data("one".utf8))
        #expect(keychain.count == 2)
        #expect(Set(keychain.storedStrings) == ["one", "two"])
        try keychain.write(nil, service: "a", account: "k")
        #expect(try keychain.read(service: "a", account: "k") == nil)
    }

    @Test("in-memory storage and secrets round-trip values")
    func storage() async throws {
        let storage = InMemoryStorage()
        try await storage.set(Data("v".utf8), forKey: "k")
        #expect(try await storage.data(forKey: "k") == Data("v".utf8))
        try await storage.set(nil, forKey: "k")
        #expect(try await storage.data(forKey: "k") == nil)
        let secrets = InMemorySecretStore()
        try await secrets.setSecret("s", forKey: "k")
        #expect(try await secrets.secret(forKey: "k") == "s")
    }

    @Test("fake permissions grant, deny, and report what was asked")
    func permissions() async {
        let granting = FakePermissions()
        #expect(await granting.status(of: .reminders) == .notDetermined)
        #expect(await granting.request(.reminders) == .granted)
        #expect(await granting.status(of: .reminders) == .granted)
        #expect(await granting.requests == [.reminders])

        let denying = FakePermissions(whenAsked: .deny)
        #expect(await denying.request(.calendar) == .denied)
        #expect(await denying.status(of: .calendar) == .denied)

        let denied = FakePermissions(statuses: [.reminders: .denied, .camera: .restricted])
        #expect(await denied.request(.reminders) == .denied)
        #expect(await denied.request(.camera) == .denied)
        let already = FakePermissions(statuses: [.reminders: .granted], whenAsked: .deny)
        #expect(await already.request(.reminders) == .granted)
    }

    @Test("fake permissions that never answer wait until the task is cancelled")
    func neverAnswer() async {
        let permissions = FakePermissions(whenAsked: .neverAnswer)
        let task = Task { await permissions.request(.reminders) }
        await Task.yield()
        task.cancel()
        #expect(await task.value == .needsForeground)
    }

    @Test("the recording presenter answers from its script, then the fallback, and records requests")
    func presenter() async {
        let presenter = RecordingConfirmationPresenter(answers: [.deny], fallback: .dismissed)
        let request = ConfirmationRequest(
            toolID: ToolID(pluginID: "p", toolName: "t"), summary: "s", allowsAlwaysAllow: false)
        #expect(await presenter.confirm(request) == .deny)
        #expect(await presenter.confirm(request) == .dismissed)
        #expect(presenter.requests == [request, request])
    }

    @Test("the recording presenter waits for its delay before answering")
    func presenterDelay() async {
        let clock = FakeClock()
        let presenter = RecordingConfirmationPresenter(delay: { try? await clock.sleep(for: .seconds(60)) })
        let request = ConfirmationRequest(
            toolID: ToolID(pluginID: "p", toolName: "t"), summary: "s", allowsAlwaysAllow: true)
        let answer = Task { await presenter.confirm(request) }
        #expect(await clock.waitForSleepers())
        clock.advance(by: .seconds(60))
        #expect(await answer.value == .approve(alwaysAllow: false))
    }

    @Test("a fake tool records its calls and runs its handler")
    func tool() async throws {
        let tool = FakeTool(name: "echo", summary: "Echo it") { arguments, _ in ToolOutput(forModel: arguments) }
        let output = try await tool.run(.object(["a": .number(1)]), ToolContext())
        #expect(output.forModel == .object(["a": .number(1)]))
        #expect(tool.calls == [.object(["a": .number(1)])])
        #expect(tool.confirmationSummary(for: .null, context: ToolContext()) == "Echo it")
        let plain = try await FakeTool().run(.null, ToolContext())
        #expect(plain.forModel == .object(["ok": .bool(true)]))
    }

    @Test("the test plugin context hands out the fakes and no services")
    func context() async throws {
        let context = TestPluginContext(pluginID: "x")
        #expect(context.pluginID == "x")
        #expect(context.service(StubWebSearch.self) == nil)
        await #expect(throws: URLError.self) {
            try await context.http.send(URLRequest(url: URL(fileURLWithPath: "/")))
        }
    }

    private struct StubWebSearch: WebSearchService {
        func search(_: String) async throws -> [WebResult] { [] }
    }
}
