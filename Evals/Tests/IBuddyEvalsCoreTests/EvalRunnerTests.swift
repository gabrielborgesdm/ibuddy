import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import Testing

@testable import IBuddyEvalsCore

@Suite("Eval runner")
struct EvalRunnerTests {
    private func run(_ scenario: Scenario, responses: [MockResponse]) async -> EvalOutcome {
        await EvalRunner(provider: MockProvider(responses: responses)).run(scenario)
    }

    private let addMilk = Scenario(
        name: "milk", prompt: "remind me to buy milk",
        expectations: Expectations(tools: ["add_reminder"], confirmations: 1, answerContains: ["milk"]))

    @Test("a turn that does what the scenario expects passes, and the report says what happened")
    func passingTurn() async {
        let outcome = await run(
            addMilk,
            responses: [
                .toolCall(name: "add_reminder", arguments: .object(["title": .string("Buy milk")])),
                .text("Done, I added Buy milk."),
            ])

        #expect(outcome.passed, "\(outcome.failures)")
        #expect(outcome.toolsCalled == ["add_reminder"])
        #expect(outcome.confirmations == 1, "The write tool asked first")
        #expect(outcome.answer == "Done, I added Buy milk.")
    }

    @Test("each unmet expectation is a failure with a reason")
    func failingTurn() async {
        let outcome = await run(addMilk, responses: [.text("Sure thing.")])

        #expect(!outcome.passed)
        #expect(outcome.failures.count == 3, "Tools, confirmations and the missing word: \(outcome.failures)")
        #expect(outcome.failures.contains { $0.contains("add_reminder") })
    }

    @Test("the fresh-facts scenario passes when the model searches and cites, and says so when it doesn't")
    func freshFactsScenario() async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(
            path: "../../scenarios/fresh-facts-searches-chatgpt.yaml")
        let scenario = try Scenario(yaml: String(contentsOf: file, encoding: .utf8), file: file.path)
        let searching = MockProvider(
            capabilities: .mock(isOnDevice: false, supportsWebSearch: true),
            responses: [
                .searchThenCitedAnswer
            ])

        let outcome = await EvalRunner(provider: searching).run(scenario)

        #expect(outcome.passed, "\(outcome.failures)")
        #expect(outcome.searched)
        #expect(outcome.sources.count == 1)
        #expect(
            EvalReport(provider: "mock", date: Date(), outcomes: [outcome]).markdown.contains("Searched the web: yes"))

        let lazy = await EvalRunner(
            provider: MockProvider(
                capabilities: .mock(isOnDevice: false, supportsWebSearch: true), responses: [.text("It's iOS 27.")])
        ).run(scenario)
        #expect(lazy.failures.contains("the model should have searched the web"))
        #expect(lazy.failures.contains { $0.contains("at least 1 cited page") })
    }

    @Test("a scenario's earlier messages come before its prompt, with their roles")
    func historyComesFirst() async throws {
        let provider = MockProvider(responses: [.text("ok")])
        let scenario = Scenario(
            name: "h", prompt: "Why?", history: [.user("Hi"), .assistant("Hello!")], expectations: Expectations())

        _ = await EvalRunner(provider: provider).run(scenario)

        let messages = try #require(provider.requests.first).messages.filter { $0.role != .system }
        #expect(messages == [.user("Hi"), .assistant("Hello!"), .user("Why?")])
    }

    @Test("a provider that fails makes the scenario fail instead of stopping the run")
    func providerFailure() async {
        let outcome = await run(addMilk, responses: [.failure(.network)])

        #expect(!outcome.passed)
        #expect(outcome.error != nil)
    }

    @Test("an unavailable provider is reported as the reason")
    func unavailableProvider() async {
        let provider = MockProvider(availability: .unavailable(.turnedOffByUser))
        let outcome = await EvalRunner(provider: provider).run(addMilk)

        #expect(!outcome.passed)
        #expect(outcome.error?.contains(UnavailableReason.turnedOffByUser.userMessage) == true)
    }

    @Test("the model sees reminders that exist, so a question can be answered from them")
    func seededReminders() async throws {
        let provider = MockProvider(responses: [
            .toolCall(name: "list_reminders", arguments: .object([:])), .text("You have Call mum."),
        ])
        let scenario = Scenario(
            name: "list", prompt: "what's on my reminders?",
            expectations: Expectations(tools: ["list_reminders"], confirmations: 0))

        let outcome = await EvalRunner(provider: provider).run(scenario)

        #expect(outcome.passed, "\(outcome.failures)")
        let seen = try #require(provider.requests.last?.messages.compactMap(\.toolResult).first)
        #expect(seen.content.contains("Call mum"), "The seeded reminders are what the tool returns")
    }

    @Test("the report lists every scenario with its result")
    func report() async {
        let passed = await run(
            addMilk,
            responses: [
                .toolCall(name: "add_reminder", arguments: .object(["title": .string("milk")])), .text("milk added"),
            ])
        let failed = await run(addMilk, responses: [.text("no")])

        let text = EvalReport(provider: "mock", date: Date(timeIntervalSince1970: 0), outcomes: [passed, failed])
            .markdown

        #expect(text.contains("1 of 2"))
        #expect(text.contains("✅ milk"))
        #expect(text.contains("❌ milk"))
        #expect(text.contains("add_reminder"), "Failures say what was expected")
    }

    @Test("a tool in tools_include must run, and others may run too")
    func toolsIncludeAllowsOthers() {
        let expectations = Expectations(toolsInclude: ["add_event"])
        #expect(
            EvalRunner.failures(
                of: expectations, tools: ["list_events", "add_event"], confirmations: 1, answer: "Done."
            ).isEmpty)
        #expect(
            !EvalRunner.failures(of: expectations, tools: ["list_events"], confirmations: 0, answer: "Done.").isEmpty)
    }

    @Test("a turn with no answer fails, even when no tool was expected")
    func emptyAnswerFails() {
        let smallTalk = Expectations(tools: [])
        #expect(EvalRunner.failures(of: smallTalk, tools: [], confirmations: 0, answer: "Anytime!").isEmpty)
        #expect(
            EvalRunner.failures(of: smallTalk, tools: [], confirmations: 0, answer: " \n") == [
                "the model gave no answer"
            ])
    }

    @Test("opening is right when the expected tools' plugins were opened, and none for a scenario with no tool")
    func gradesOpening() {
        let owners = ["list_events": "ibuddy.calendar", "add_reminder": "ibuddy.reminders"]
        let reads = Expectations(toolsInclude: ["list_events"])
        func opened(_ ids: String..., replied: Bool = false) -> Choices { Choices(opened: ids, replied: replied) }
        #expect(EvalRunner.openedRight(reads, choices: opened("ibuddy.calendar"), owners: owners) == true)
        #expect(EvalRunner.openedRight(reads, choices: opened("ibuddy.reminders"), owners: owners) == false)
        #expect(EvalRunner.openedRight(reads, choices: opened(replied: true), owners: owners) == false)
        let smallTalk = Expectations(tools: [])
        #expect(EvalRunner.openedRight(smallTalk, choices: opened(replied: true), owners: owners) == true)
        #expect(EvalRunner.openedRight(smallTalk, choices: opened("ibuddy.calendar"), owners: owners) == false)
        #expect(
            EvalRunner.openedRight(reads, choices: nil, owners: owners) == nil, "Nothing recorded, nothing to grade")
        #expect(EvalRunner.openedRight(Expectations(), choices: opened("ibuddy.calendar"), owners: owners) == nil)
    }
}
