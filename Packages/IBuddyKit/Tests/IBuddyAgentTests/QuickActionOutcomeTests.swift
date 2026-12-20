import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// What a quick action reports about the tools that ran, and the tools a turn may be limited to.
@Suite("Quick actions: tool outcomes and allowed tools")
struct QuickActionOutcomeTests {
    private let present = Attachment(kind: "test.card", title: "Card")

    private func writer(name: String = "add_thing", fails: Bool = false) -> FakeTool {
        FakeTool(name: name, effect: .write, summary: "Add a thing") { [present] _, _ in
            fails ? .error("It failed.") : ToolOutput(forModel: .object(["ok": .bool(true)]), attachments: [present])
        }
    }

    private func toolID(_ name: String) -> ToolID { ToolID(pluginID: "test.plugin", toolName: name) }

    @Test("a declined run is left out, a failed one is marked, and a successful one carries what it did")
    func outcomes() async throws {
        let write = writer()
        let failing = writer(name: "add_other", fails: true)
        let read = FakeTool(name: "look_up", effect: .read, trust: .untrusted) { _, _ in
            ToolOutput(forModel: .string("text"), attachments: [Attachment(kind: "x", title: "X")])
        }
        let rig = try QuickActionTests.rig(
            tools: [write, failing, read],
            responses: [
                .toolCall(name: "add_thing", arguments: .object([:])),
                .toolCall(name: "add_other", arguments: .object([:])),
                .toolCall(name: "look_up", arguments: .object([:])), .text("Done."),
            ])
        let approved = IntentConfirmationPresenter { _ in }
        let result = await rig.quickAction.ask("go", confirmations: approved)

        let outcomes = result.toolOutcomes
        #expect(outcomes.map(\.toolID) == [toolID("add_thing"), toolID("add_other"), toolID("look_up")])
        #expect(outcomes.map(\.effect) == [.write, .write, .read])
        #expect(outcomes.map(\.failed) == [false, true, false])
        #expect(outcomes[0].attachments == [present])
        #expect(outcomes[1].attachments.isEmpty, "A failed run has no attachments")
        #expect(outcomes[2].policy.trust == .untrusted)

        struct Declined: Error {}
        let denyRig = try QuickActionTests.rig(
            tools: [writer()],
            responses: [.toolCall(name: "add_thing", arguments: .object([:])), .text("Nothing added.")])
        let denied = await denyRig.quickAction.ask(
            "go", confirmations: IntentConfirmationPresenter { _ in throw Declined() })
        #expect(denied.toolOutcomes.isEmpty, "A declined run has no outcome")
    }

    /// A presenter whose user never answers, as when Siri goes away.
    private struct Silent: ConfirmationPresenter {
        func confirm(_: ConfirmationRequest) async -> ConfirmationAnswer { .dismissed }
    }

    @Test("a confirmation nobody answered, or arguments refused before it ran, is not a failure")
    func dismissedIsNotFailed() async throws {
        let dismissed = try QuickActionTests.rig(
            tools: [writer()],
            responses: [.toolCall(name: "add_thing", arguments: .object([:])), .text("Nothing added.")])
        let unanswered = await dismissed.quickAction.ask("go", confirmations: Silent())
        #expect(unanswered.toolOutcomes.map(\.failed) == [false], "Nothing ran, so nothing failed")

        let strict = FakeTool(
            name: "add_strict",
            parameters: .object(properties: ["title": .string(description: "A title")], required: ["title"]),
            effect: .read
        ) { _, _ in ToolOutput(forModel: .string("ok")) }
        let invalid = try QuickActionTests.rig(
            tools: [strict], responses: [.toolCall(name: "add_strict", arguments: .object([:])), .text("Sorry.")])
        let refused = await invalid.quickAction.ask("go", confirmations: Silent())
        #expect(refused.toolOutcomes.map(\.failed) == [false], "Arguments refused before it ran")
    }

    @Test("with allowedTools set, the model is offered only those tools, others are refused, and no search is asked")
    func allowedTools() async throws {
        let ran = Mutex<[String]>([])
        let add = FakeTool(name: "add_thing", effect: .write, summary: "Add") { _, _ in
            ran.withLock { $0.append("add") }
            return ToolOutput(forModel: .string("ok"))
        }
        let list = FakeTool(name: "list_things", effect: .read) { _, _ in
            ran.withLock { $0.append("list") }
            return ToolOutput(forModel: .string("secret"))
        }
        let rig = try QuickActionTests.rig(
            tools: [add, list],
            responses: [
                .toolCall(name: "list_things", arguments: .object([:])),
                .toolCall(name: "add_thing", arguments: .object([:])), .text("Done."),
            ])
        let result = await rig.quickAction.ask(
            "go", confirmations: IntentConfirmationPresenter { _ in }, allowedTools: [toolID("add_thing")])

        #expect(ran.withLock { $0 } == ["add"], "list_things never ran")
        let first = try #require(rig.provider.requests.first)
        #expect(first.tools.map(\.name) == ["add_thing"], "Only the allowed tool is offered")
        #expect(!first.webSearch, "No web search")
        let refused = try #require(rig.provider.requests.dropFirst().first.flatMap { toolResults(in: $0).first })
        #expect(refused.content.contains("There is no tool named 'list_things'"))
        #expect(result.toolOutcomes.map(\.toolID) == [toolID("add_thing")])
    }
}
