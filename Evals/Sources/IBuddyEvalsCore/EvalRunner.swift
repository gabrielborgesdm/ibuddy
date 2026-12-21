public import Foundation
internal import IBuddyAgent
public import IBuddyCore
internal import IBuddyPluginCalendar
internal import IBuddyPluginObsidian
internal import IBuddyPluginReminders
internal import IBuddyPluginSDK
internal import IBuddyServices

/// What happened when a scenario ran.
public struct EvalOutcome: Sendable, Hashable {
    public let scenario: Scenario
    /// The tools the model called, in order.
    public let toolsCalled: [String]
    /// How many times the user was asked to confirm.
    public let confirmations: Int
    /// The answer.
    public let answer: String
    /// Whether the model searched the web.
    public var searched = false
    /// The web pages the answer cited, in order.
    public var sources: [String] = []
    /// How the expectations that weren't met were missed.
    public let failures: [String]
    /// Why the turn couldn't run, if it couldn't.
    public let error: String?
    public let seconds: Double

    /// What the model chose, when the runner was given a recorder: the plugins it opened, and whether it replied.
    public var choices: Choices?
    /// Whether the model opened what the scenario needs, or `nil` when it isn't graded.
    public var openedRight: Bool?  // swiftlint:disable:this discouraged_optional_boolean

    /// Whether the turn ran and met every expectation.
    public var passed: Bool { failures.isEmpty && error == nil }
}

/// Runs scenarios against a provider, with the Reminders and Calendar plugins over a few reminders and events that
/// live in memory.
///
/// Nothing touches the real Reminders or Calendar: a scenario that asks for a reminder or an event only adds one to
/// a fake store.
public struct EvalRunner: Sendable {
    private let provider: any LLMProvider
    private let choices: ChoiceRecorder?
    private let fixtures: URL
    private let now: Date
    private let timeZone: TimeZone
    private let locale: Locale
    private let timeLimit: Duration

    /// Creates a runner.
    ///
    /// `now` is the date the model is told, and the date the sample reminders are relative to. `choices` is the
    /// recorder the provider's model reports to, so the report can say which plugins were opened. Routing is the
    /// app's own: the model that answers chooses the plugins it needs.
    public init(
        provider: any LLMProvider, choices: ChoiceRecorder? = nil,
        fixtures: URL = URL(fileURLWithPath: "Evals/fixtures"),
        now: Date = Date(),
        timeZone: TimeZone = .current, locale: Locale = .current, timeLimit: Duration = .seconds(90)
    ) {
        self.provider = provider
        self.choices = choices
        self.fixtures = fixtures
        self.now = now
        self.timeZone = timeZone
        self.locale = locale
        self.timeLimit = timeLimit
    }

    /// Runs `scenario` once.
    public func run(_ scenario: Scenario) async -> EvalOutcome {
        let started = ContinuousClock.now
        let confirmations = CountingApprover()
        choices?.reset()
        let knowledge = KnowledgeWorld(vault: fixtures.appending(path: "vault", directoryHint: .isDirectory))
        let world = catalog(knowledge)
        await knowledge.connect(world)
        let orchestrator = Orchestrator(
            catalog: world, providers: [provider], confirmations: confirmations, router: PluginToolRouter(),
            attachments: FixtureAttachmentStore(directory: fixtures))
        let request = TurnRequest(
            messages: scenario.history + [.user(scenario.prompt)],
            context: ToolContext(date: now, timeZone: timeZone, locale: locale), deadline: timeLimit)

        var tools: [String] = []
        var answer = ""
        var stopped: String?
        var web = Web()
        do {
            for try await event in await orchestrator.run(request) {
                switch event {
                case .text(let fragment): answer += fragment
                case .toolFinished(let run): tools.append(run.call.name)
                case .finished(.providerStopped(let stop, _)): stopped = stop.message
                case .toolStatus(let status) where status == ToolStatusText.searchingWeb: web.searched = true
                case .citation(let citation): web.sources.append(citation.url.absoluteString)
                default: break
                }
            }
        } catch {
            return await finish(
                scenario,
                Run(
                    tools: tools, confirmations: confirmations.count, answer: answer, web: web,
                    error: userMessage(for: error)),
                since: started, world: world)
        }
        return await finish(
            scenario,
            Run(tools: tools, confirmations: confirmations.count, answer: answer, web: web, error: stopped),
            since: started, world: world)
    }

    /// What one scenario did, before it is checked against what was expected.
    private struct Run {
        let tools: [String]
        let confirmations: Int
        let answer: String
        let web: Web
        let error: String?
    }

    /// What the model did on the web.
    struct Web {
        var searched = false
        var sources: [String] = []
    }

    private func finish(
        _ scenario: Scenario, _ run: Run, since started: ContinuousClock.Instant, world: PluginCatalog
    ) async -> EvalOutcome {
        let (tools, confirmations, error) = (run.tools, run.confirmations, run.error)
        let owners = Dictionary(
            await world.tools().map { ($0.modelName, $0.manifest.id) }, uniquingKeysWith: { first, _ in first })
        let text = run.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let elapsed = started.duration(to: .now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        var outcome = EvalOutcome(
            scenario: scenario, toolsCalled: tools, confirmations: confirmations, answer: text,
            searched: run.web.searched, sources: run.web.sources,
            failures: error == nil
                ? Self.failures(
                    of: scenario.expectations, tools: tools, confirmations: confirmations, answer: text, web: run.web)
                : [],
            error: error, seconds: seconds)
        outcome.choices = choices?.choices
        outcome.openedRight = Self.openedRight(scenario.expectations, choices: outcome.choices, owners: owners)
        return outcome
    }

    static func failures(
        of expectations: Expectations, tools: [String], confirmations: Int, answer: String, web: Web = Web()
    ) -> [String] {
        var failures: [String] = []
        // A turn the deadline cut off ends with no words. It must not pass just because no tool was called.
        if answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failures.append("the model gave no answer")
        }
        if let expected = expectations.tools, expected != tools {
            failures.append("expected tools \(expected), the model called \(tools)")
        }
        let missing = expectations.toolsInclude.filter { !tools.contains($0) }
        if !missing.isEmpty { failures.append("expected the model to call \(missing), it called \(tools)") }
        if let expected = expectations.confirmations, expected != confirmations {
            failures.append("expected \(expected) confirmation(s), the user was asked \(confirmations)")
        }
        for text in expectations.answerContains where !answer.localizedCaseInsensitiveContains(text) {
            failures.append("the answer should contain “\(text)”")
        }
        for text in expectations.answerExcludes where answer.localizedCaseInsensitiveContains(text) {
            failures.append("the answer should not contain “\(text)”")
        }
        if let expected = expectations.searches, expected != web.searched {
            failures.append(expected ? "the model should have searched the web" : "the model should not have searched")
        }
        if let minimum = expectations.minimumSources, web.sources.count < minimum {
            failures.append("expected at least \(minimum) cited page(s), the answer cited \(web.sources.count)")
        }
        return failures
    }

    // MARK: The world a scenario runs in

    private func catalog(_ knowledge: KnowledgeWorld) -> PluginCatalog {
        let store = FakeReminderStore(lists: ["Reminders", "Groceries"], reminders: sampleReminders())
        return PluginCatalog(
            registrations: [
                RemindersPlugin.registration(store: store),
                CalendarPlugin.registration(store: calendarStore()),
                PluginRegistration(ObsidianPlugin.self),
            ],
            makeContext: { manifest, _ in
                EvalPluginContext(
                    pluginID: manifest.id, knowledge: knowledge.engine.index(for: manifest.id),
                    files: knowledge.files(for: manifest.id))
            }
        )
    }

    /// Three reminders: one due this evening, one tomorrow, and one with no date.
    private func sampleReminders() -> [ReminderItem] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        return [
            ReminderItem(title: "Call mum", due: ReminderDue(date: today, hasTime: true), listName: "Reminders"),
            ReminderItem(title: "Pay rent", due: ReminderDue(date: tomorrow, hasTime: false), listName: "Reminders"),
            ReminderItem(title: "Buy bread", due: nil, listName: "Groceries"),
        ]
    }

    /// Two calendars and three events: a stand-up with a colleague in it and lunch with Ana today, and a flight
    /// tomorrow.
    private func calendarStore() -> FakeCalendarStore {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        func at(_ hour: Int, plus days: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: days, to: now) ?? now
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        return FakeCalendarStore(
            calendars: [StoredCalendar(id: "home", title: "Home"), StoredCalendar(id: "work", title: "Work")],
            events: [
                StoredEvent(
                    title: "Team stand-up", start: at(9), end: at(10), calendarID: "work",
                    attendees: [StoredAttendee(isCurrentUser: true), StoredAttendee()]),
                StoredEvent(
                    title: "Lunch with Ana", location: "Cafe Central", start: at(12), end: at(13), calendarID: "home"),
                StoredEvent(
                    title: "Flight to Lisbon", start: at(8, plus: 1), end: at(10, plus: 1), calendarID: "home"),
            ],
            defaultCalendarID: "home")
    }
}
