import Foundation
import Testing

@testable import IBuddyEvalsCore

@Suite("Scenario files")
struct ScenarioTests {
    @Test("a scenario file is read into a prompt and its expectations")
    func readsAScenario() throws {
        let scenario = try Scenario(
            yaml: """
                # A demo phrase.
                name: buy-milk
                description: "Adds a reminder, after asking"
                prompt: "remind me to buy milk tomorrow at 9"
                expect:
                  tools: [add_reminder]
                  confirmations: 1
                  answer_contains: ["milk", 'tomorrow, at 9']
                  answer_excludes: [sorry]
                """, file: "buy-milk.yaml")

        #expect(scenario.name == "buy-milk")
        #expect(scenario.summary == "Adds a reminder, after asking")
        #expect(scenario.prompt == "remind me to buy milk tomorrow at 9")
        #expect(scenario.expectations.tools == ["add_reminder"])
        #expect(scenario.expectations.confirmations == 1)
        #expect(scenario.expectations.answerContains == ["milk", "tomorrow, at 9"], "Commas inside quotes stay")
        #expect(scenario.expectations.answerExcludes == ["sorry"])
    }

    @Test("a block list works, and the name defaults to the file name")
    func blockListsAndDefaultName() throws {
        let scenario = try Scenario(
            yaml: """
                prompt: hello
                expect:
                  tools: []
                """, file: "greeting.yaml")
        #expect(scenario.name == "greeting")
        #expect(scenario.expectations.tools == [], "An empty list means the model must call nothing")
        #expect(scenario.expectations.confirmations == nil, "What isn't written isn't checked")
    }

    @Test("a scenario without a prompt, or with a bad line, is refused with the file name")
    func malformedFiles() {
        #expect(throws: ScenarioError.self) { try Scenario(yaml: "name: x", file: "x.yaml") }
        #expect(throws: ScenarioError.self) { try Scenario(yaml: "prompt hello", file: "y.yaml") }
        #expect(throws: ScenarioError.self) {
            try Scenario(yaml: "prompt: a\nexpect:\n  confirmations: many", file: "z.yaml")
        }
    }

    @Test("a scenario can start from earlier messages, each saying who said it")
    func readsHistory() throws {
        let scenario = try Scenario(
            yaml: """
                prompt: "Why?"
                history:
                  - "user: Hi"
                  - "assistant: Hello! How can I help you?"
                """, file: "h.yaml")
        #expect(scenario.history == [.user("Hi"), .assistant("Hello! How can I help you?")])
        #expect(try Scenario(yaml: "prompt: a", file: "n.yaml").history.isEmpty)
    }

    @Test("a history line that doesn't say who said it is refused")
    func badHistoryLine() {
        #expect(throws: ScenarioError.self) {
            try Scenario(yaml: "prompt: a\nhistory: [\"Hi there\"]", file: "b.yaml")
        }
    }

    @Test("the scenarios in the repository all load")
    func repositoryScenariosLoad() throws {
        var directory = URL(fileURLWithPath: #filePath)
        while !FileManager.default.fileExists(atPath: directory.appending(path: "scenarios").path) {
            directory.deleteLastPathComponent()
            guard directory.path != "/" else { throw ScenarioError(file: "Evals", message: "no scenarios folder") }
        }
        let scenarios = try Scenario.load(from: directory.appending(path: "scenarios"))
        #expect(
            Set(scenarios.map(\.name)).isSuperset(of: [
                "remind-me-to-buy-milk", "whats-on-my-reminders", "whats-due-today",
            ]))
    }
}
