import Foundation
import IBuddyCore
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

    @Test("tools_include lists tools that must run, with others allowed")
    func readsToolsInclude() throws {
        let scenario = try Scenario(
            yaml: "prompt: a\nexpect:\n  tools_include: [list_events, add_event]", file: "i.yaml")
        #expect(scenario.expectations.toolsInclude == ["list_events", "add_event"])
        #expect(scenario.expectations.tools == nil)
    }

    @Test("a history can hold a tool call and its result")
    func readsToolHistory() throws {
        let scenario = try Scenario(
            yaml: """
                prompt: "and tomorrow?"
                history:
                  - "user: what is on today?"
                  - "assistant calls: list_events"
                  - "tool: list_events: Stand-up at 9."
                  - "assistant: Stand-up at 9."
                """, file: "t.yaml")
        let call = try #require(scenario.history[1].toolCalls.first)
        #expect(call.name == "list_events")
        #expect(
            scenario.history[2].toolResult
                == ToolResultPayload(callID: call.id, name: "list_events", content: "Stand-up at 9."))
        #expect(throws: ScenarioError.self) {
            try Scenario(yaml: "prompt: a\nhistory:\n  - \"tool: list_events: nothing\"", file: "u.yaml")
        }
    }

    @Test("a scenario can skip a provider")
    func skipsAProvider() throws {
        let scenario = try Scenario(yaml: "prompt: hola\nskip_on: [apple, mock]\n", file: "skip.yaml")
        #expect(scenario.skipOn == ["apple", "mock"])
        #expect(try Scenario(yaml: "prompt: hi\n", file: "none.yaml").skipOn.isEmpty)
    }

    @Test("a history line can attach an image from the fixtures")
    func imageInHistory() throws {
        let scenario = try Scenario(
            yaml:
                "prompt: young or old?\nhistory:\n  - \"user with image dog.jpg: What is in this photo?\"\n  - \"assistant: A dog.\"",
            file: "t.yaml")
        let message = try #require(scenario.history.first)
        #expect(message.content == "What is in this photo?")
        let image = try #require(message.attachments.first)
        #expect(image.kind == .image && image.storagePath == "dog.jpg" && image.filename == "dog.jpg")
        for bad in ["user with image dog.jpg", "user with image ../dog.jpg: hi", "user with image : hi"] {
            #expect(throws: ScenarioError.self) {
                try Scenario(yaml: "prompt: a\nhistory: [\"\(bad)\"]", file: "b.yaml")
            }
        }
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
        for image in scenarios.flatMap(\.history).flatMap(\.attachments) {
            #expect(
                FileManager.default.fileExists(atPath: directory.appending(path: "fixtures/\(image.storagePath)").path),
                "\(image.storagePath) is in the fixtures")
        }
        #expect(
            Set(scenarios.map(\.name)).isSuperset(of: [
                "remind-me-to-buy-milk", "whats-on-my-reminders", "whats-due-today", "calendar-pt-this-week",
                "calendar-follow-up-tomorrow", "calendar-after-two-refusals", "small-talk-thanks", "poem-longer",
                "poem-shorter", "poem-longer-pt", "poem-title", "photo-question", "after-poem-remind-me",
                "after-poem-calendar", "need-to-buy-milk", "listing-then-reminder",
            ]))
    }
}
