import IBuddyCore
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

private actor FakeSystem: SystemPermissionAdapter {
    private var statuses: [SystemPermission: PermissionStatus]
    private let answer: PermissionPromptResult?
    private(set) var prompts: [SystemPermission] = []

    /// `answer` is what the prompt returns, or `nil` for a prompt that is never answered.
    init(statuses: [SystemPermission: PermissionStatus] = [:], answer: PermissionPromptResult? = .granted) {
        self.statuses = statuses
        self.answer = answer
    }

    func status(of permission: SystemPermission) async -> PermissionStatus { statuses[permission] ?? .notDetermined }

    func requestAccess(to permission: SystemPermission) async -> PermissionPromptResult {
        prompts.append(permission)
        guard let answer else {
            while !Task.isCancelled { await Task.yield() }
            return .unavailable
        }
        statuses[permission] = answer == .granted ? .granted : .denied
        return answer
    }
}

/// Records when a turn's time budget is paused, and when the system prompt is shown.
private actor TimeLog: TimeBudgetPausing, SystemPermissionAdapter {
    private(set) var entries: [String] = []

    func pause() { entries.append("pause") }
    func resume() { entries.append("resume") }
    func status(of _: SystemPermission) async -> PermissionStatus { .notDetermined }

    func requestAccess(to _: SystemPermission) async -> PermissionPromptResult {
        entries.append("prompt")
        return .granted
    }
}

@Suite("System permissions broker")
struct PermissionsTests {
    @Test(.spec("plugin-sdk/permission-requested-on-first-use"))
    func permissionRequestedOnFirstUse() async {
        let system = FakeSystem(answer: .granted)
        let broker = SystemPermissionsBroker(adapter: system)

        let outcome = await broker.requireAccess(to: .reminders)

        #expect(await system.prompts == [.reminders], "The system prompt was shown before the tool proceeded")
        #expect(outcome == nil, "Access was granted, so the tool can go ahead")
        #expect(await broker.status(of: .reminders) == .granted)
    }

    @Test(.spec("plugin-sdk/permission-denied"))
    func permissionDenied() async throws {
        let system = FakeSystem(statuses: [.reminders: .denied])
        let broker = SystemPermissionsBroker(adapter: system)

        let outcome = try #require(await broker.requireAccess(to: .reminders))

        #expect(outcome.isError)
        let message = try #require(outcome.forModel["error"]?.stringValue)
        #expect(message.contains("permission denied"))
        #expect(message.contains("Reminders"))
        #expect(outcome.actions == [.openSettings])
        #expect(await system.prompts.isEmpty, "A denied permission isn't asked for again")
    }

    @Test("an already-granted permission doesn't prompt")
    func alreadyGranted() async {
        let system = FakeSystem(statuses: [.reminders: .granted])
        let broker = SystemPermissionsBroker(adapter: system)
        #expect(await broker.request(.reminders) == .granted)
        #expect(await system.prompts.isEmpty)
    }

    @Test("a prompt the user denies is reported as denied")
    func userDenies() async {
        let broker = SystemPermissionsBroker(adapter: FakeSystem(answer: .denied))
        #expect(await broker.request(.reminders) == .denied)
        #expect(await broker.status(of: .reminders) == .denied)
    }

    @Test("a prompt the system can't show asks the app to take over")
    func promptUnavailable() async {
        let broker = SystemPermissionsBroker(adapter: FakeSystem(answer: .unavailable))
        #expect(await broker.request(.reminders) == .needsForeground)
    }

    @Test("a prompt that isn't answered within the wait asks the app to take over")
    func promptNotAnsweredInTime() async {
        let clock = FakeClock()
        let broker = SystemPermissionsBroker(
            adapter: FakeSystem(answer: nil), promptWait: .seconds(10), clock: clock)
        let result = Task { await broker.request(.reminders) }
        #expect(await clock.waitForSleepers())
        clock.advance(by: .seconds(10))
        #expect(await result.value == .needsForeground)
    }

    @Test("an answer that arrives within the wait wins")
    func promptAnsweredInTime() async {
        let clock = FakeClock()
        let broker = SystemPermissionsBroker(
            adapter: FakeSystem(answer: .granted), promptWait: .seconds(10), clock: clock)
        #expect(await broker.request(.reminders) == .granted)
    }

    @Test("access errors name the permission for the model")
    func displayNames() {
        #expect(SystemPermission.reminders.displayName == "Reminders")
        #expect(SystemPermission.localNetwork.displayName == "Local Network")
        #expect(SystemPermission.allCases.allSatisfy { !$0.displayName.isEmpty })
    }
}

@Suite("Plugin context and adapters")
struct PluginContextTests {
    private struct Echo: WebSearchService {
        func search(_: String) async throws -> [WebResult] { [] }
    }

    private struct Resolver: ServiceResolving {
        let service: (any PluginService)?
        func resolve(_ key: ServiceKey) -> (any PluginService)? { key == Echo.serviceKey ? service : nil }
    }

    private func context(resolving service: (any PluginService)?) -> LivePluginContext {
        LivePluginContext(
            pluginID: "ibuddy.test", storage: InMemoryStorage(), secrets: InMemorySecretStore(),
            permissions: FakePermissions(), http: UnreachableHTTPClient(), services: Resolver(service: service))
    }

    @Test("a live context resolves a provided service by its type, and nothing when it's missing")
    func resolvesServices() {
        #expect(context(resolving: Echo()).service(Echo.self) != nil)
        #expect(context(resolving: nil).service(Echo.self) == nil)
        #expect(context(resolving: Echo()).service(MusicServiceStub.self) == nil)
        #expect(context(resolving: nil).pluginID == "ibuddy.test")
    }

    private struct MusicServiceStub: MusicService {
        func play(_: String) async throws {}
    }

    @Test("the EventKit adapter doesn't claim permissions it can't ask for")
    func eventKitAdapterIgnoresOtherPermissions() async {
        let adapter = EventKitPermissionAdapter()
        #expect(await adapter.status(of: .camera) == .notDetermined)
        #expect(await adapter.requestAccess(to: .camera) == .unavailable)
    }

    @Test("a foreground-only permission result tells the app which permission to ask for")
    func needsForegroundResult() async throws {
        let broker = SystemPermissionsBroker(
            adapter: NeverAnswering(), promptWait: .milliseconds(1), clock: ContinuousClock())
        let output = try #require(await broker.requireAccess(to: .reminders))
        #expect(output.needsForegroundPermission == .reminders)
        #expect(output.isError)
    }

    private struct NeverAnswering: SystemPermissionAdapter {
        func status(of _: SystemPermission) async -> PermissionStatus { .notDetermined }
        func requestAccess(to _: SystemPermission) async -> PermissionPromptResult {
            while !Task.isCancelled { await Task.yield() }
            return .unavailable
        }
    }

    @Test("an unanswered prompt that ignores cancellation still ends at the wait")
    func promptThatIgnoresCancellationTimesOut() async {
        // EventKit's request doesn't stop when its task is cancelled, so the wait can't depend on that.
        struct Stubborn: SystemPermissionAdapter {
            func status(of _: SystemPermission) async -> PermissionStatus { .notDetermined }
            func requestAccess(to _: SystemPermission) async -> PermissionPromptResult {
                await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
                return .granted
            }
        }
        let clock = FakeClock()
        let broker = SystemPermissionsBroker(adapter: Stubborn(), promptWait: .seconds(10), clock: clock)

        let asking = Task { await broker.request(.reminders) }
        #expect(await clock.waitForSleepers(1))
        clock.advance(by: .seconds(10))

        #expect(await asking.value == .needsForeground)
    }

    @Test("the turn's time budget is paused while the system prompt is up")
    func promptPausesTheTurnBudget() async {
        let log = TimeLog()
        let broker = SystemPermissionsBroker(adapter: log)

        let result = await TurnTimeBudget.$current.withValue(log) { await broker.request(.reminders) }

        #expect(result == .granted)
        #expect(await log.entries == ["pause", "prompt", "resume"])
    }

    @Test("a permission that is already decided doesn't touch the turn's time budget")
    func decidedPermissionDoesNotPause() async {
        let log = TimeLog()
        let broker = SystemPermissionsBroker(adapter: FakeSystem(statuses: [.reminders: .granted]))

        _ = await TurnTimeBudget.$current.withValue(log) { await broker.request(.reminders) }

        #expect(await log.entries.isEmpty)
    }
}

@Suite("Speech permission adapter")
struct SpeechPermissionAdapterTests {
    @Test("it answers only for the microphone and speech recognition, so it can't grant a plugin anything")
    func answersOnlyForDictation() async {
        let adapter = SpeechPermissionAdapter()

        #expect(await adapter.status(of: .reminders) == .notDetermined)
        #expect(await adapter.requestAccess(to: .reminders) == .unavailable)
        #expect(await adapter.requestAccess(to: .calendarWriteOnly) == .unavailable)
    }
}
