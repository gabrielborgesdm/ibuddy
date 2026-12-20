import Foundation
import IBuddyCore
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyProviders

private func definition(_ name: String) -> ToolDefinition {
    ToolDefinition(name: name, description: name, parameters: .object(properties: [:], required: [], description: nil))
}

private let calendar = ToolGroup(
    id: "ibuddy.calendar", name: "Calendar", description: "Read your calendar, and add events.",
    toolNames: ["list_events", "add_event", "update_event", "delete_event"])
private let reminders = ToolGroup(
    id: "ibuddy.reminders", name: "Reminders", description: "Read your reminders, and add new ones.",
    toolNames: ["list_reminders", "add_reminder"])
private let allTools = (calendar.toolNames + reminders.toolNames).map(definition)

private func setup(
    groups: [ToolGroup] = [calendar, reminders], tools: [ToolDefinition] = allTools,
    toolUse: ToolUse = .chooseFirst, open: Set<String> = [], max: Int = 6
) -> OnDeviceToolSetup {
    OnDeviceToolSetup.normalizing(
        tools: tools, groups: groups, toolUse: toolUse, openGroupIDs: open, maxOpenTools: max)
}

// MARK: The steps

@Suite("On-device tool steps")
struct OnDeviceToolStepTests {
    private let rules = OnDeviceToolRules(setup())

    @Test("step 1: every opener and reply, a call required")
    func firstStep() {
        let step = rules.step(called: [])
        #expect(step.openers == [calendar.id, reminders.id])
        #expect(step.tools.isEmpty)
        #expect(step.offersReply)
        #expect(step.mode == .required)
    }

    @Test("step 2: after an opener the group's tools join, the other opener and reply stay, a call is still required")
    func afterAnOpener() {
        let step = rules.step(called: ["open_calendar"])
        #expect(step.openers == [reminders.id])
        #expect(step.tools == calendar.toolNames)
        #expect(step.offersReply)
        #expect(step.mode == .required)
    }

    @Test(.spec("tool-routing/the-turn-ends-after-the-choice"))
    func afterATool() {
        let step = rules.step(called: ["open_calendar", "list_events"])
        #expect(step.tools == calendar.toolNames)
        #expect(step.openers == [reminders.id])
        #expect(!step.offersReply, "The model answers or calls again, with no reply")
        #expect(step.mode == .allowed)
    }

    @Test("after replying nothing is offered and the model writes its answer")
    func afterReplying() {
        let step = rules.step(called: ["reply"])
        #expect(step == OnDeviceToolRules.Step(openers: [], tools: [], offersReply: false, mode: .disallowed))
    }

    @Test(
        .spec("providers/opening-and-calling-in-one-response"), .spec("providers/opening-and-replying-in-one-response"))
    func severalCallsInOneResponse() {
        // A group's tool wins, then reply, then an opener.
        #expect(rules.step(called: ["open_calendar", "list_events", "reply"]).mode == .allowed)
        // Replying after opening (or before) must end the choice: a required step that still offered reply let the
        // model call it again and again until the turn's deadline, with no answer.
        for called in [["open_calendar", "reply"], ["reply", "open_calendar"], ["open_calendar", "reply", "reply"]] {
            let replied = rules.step(called: called)
            #expect(replied.mode == .disallowed, "Replying wins, so the model writes its answer")
            #expect(replied.tools.isEmpty && replied.openers.isEmpty && !replied.offersReply)
        }
        let both = rules.step(called: ["open_calendar", "open_reminders", "add_reminder"])
        #expect(both.tools == calendar.toolNames + reminders.toolNames, "Every opener called is open")
        #expect(both.openers.isEmpty)
    }

    @Test("with groups and no choice asked for, the steps start where a tool was called")
    func autoWithGroupsStartsAtStepThree() {
        let auto = OnDeviceToolRules(setup(toolUse: .auto, open: [calendar.id]))
        let step = auto.step(called: [])
        #expect(step.tools == calendar.toolNames)
        #expect(step.openers == [reminders.id])
        #expect(!step.offersReply)
        #expect(step.mode == .allowed)
    }

    @Test("a tool in no group is always open")
    func toolsInNoGroupAreAlwaysOpen() {
        let rules = OnDeviceToolRules(
            setup(groups: [reminders], tools: (reminders.toolNames + ["search_notes"]).map(definition)))
        #expect(rules.step(called: []).tools == ["search_notes"])
        #expect(rules.step(called: ["open_reminders"]).tools == ["list_reminders", "add_reminder", "search_notes"])
    }

    @Test(.spec("tool-routing/a-plugin-that-doesn-t-fit-isn-t-offered-to-open"))
    func aPluginThatDoesNotFitIsNotOffered() {
        let tight = OnDeviceToolRules(setup(max: 5))
        #expect(tight.step(called: []).openers == [calendar.id, reminders.id], "Each fits on its own")
        let afterCalendar = tight.step(called: ["open_calendar"])
        #expect(afterCalendar.openers.isEmpty, "Four open tools leave no room for two more")
        #expect(afterCalendar.tools == calendar.toolNames)
        #expect(
            tight.answer(name: "open_reminders", called: ["open_calendar"])
                == .unknown("There is no tool named open_reminders."))
    }

    @Test(.spec("tool-routing/a-plugin-used-earlier-starts-closed"))
    func aPluginUsedEarlierStartsClosed() {
        let call = ToolCall(id: "c1", name: "list_events", arguments: .object([:]))
        let earlier: [ChatMessage] = [
            .user("what's on today?"), .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "list_events", content: "[]")), .assistant("Nothing."),
            .user("thanks!"),
        ]
        #expect(AppleFoundationModelProvider.groupsStartingOpen([calendar, reminders], in: earlier).isEmpty)
        let resumed =
            Array(earlier.dropLast(2)) + [.tool(ToolResultPayload(callID: "c1", name: "list_events", content: "[]"))]
        #expect(AppleFoundationModelProvider.groupsStartingOpen([calendar, reminders], in: resumed).isEmpty == false)
    }

    @Test(.spec("providers/two-groups-with-the-same-opener-name"))
    func openerNamesAreSafeAndUnique() {
        let first = ToolGroup(id: "ibuddy.calendar", name: "A", description: "a", toolNames: ["one"])
        let second = ToolGroup(id: "other.calendar", name: "B", description: "b", toolNames: ["two"])
        let third = ToolGroup(id: "x.Weird Name!", name: "C", description: "c", toolNames: ["three"])
        let rules = OnDeviceToolRules(
            setup(groups: [first, second, third], tools: ["one", "two", "three"].map(definition)))
        #expect(rules.openerNames[first.id] == "open_calendar")
        #expect(rules.openerNames[second.id] == "open_calendar_2")
        #expect(rules.openerNames[third.id] == "open_weird_name_")
    }

    // MARK: Answering a call

    @Test("an opener or reply gets its fixed result, a tool of an open group goes to the agent")
    func answers() {
        #expect(
            rules.answer(name: "open_calendar", called: []) == .fixed("Calendar is open. Its tools are available now."))
        #expect(rules.answer(name: "reply", called: []) == .fixed(OnDeviceToolRules.replyResult))
        #expect(rules.answer(name: "list_events", called: ["open_calendar"]) == .agent)
    }

    @Test(.spec("providers/a-closed-group-s-tool-is-refused"))
    func aClosedGroupsToolIsRefused() {
        #expect(rules.answer(name: "add_reminder", called: []) == .unknown("There is no tool named add_reminder."))
        #expect(
            rules.answer(name: "add_reminder", called: ["open_calendar"])
                == .unknown("There is no tool named add_reminder."))
        #expect(rules.answer(name: "reply", called: ["list_events"]) == .unknown("There is no tool named reply."))
    }

    // MARK: Reading a request strictly

    @Test("a name that isn't a tool is dropped, a tool stays in the first group, and an empty group goes")
    func normalising() {
        let stray = ToolGroup(id: "a", name: "A", description: "a", toolNames: ["list_events", "ghost"])
        let duplicate = ToolGroup(id: "b", name: "B", description: "b", toolNames: ["list_events", "add_event"])
        let empty = ToolGroup(id: "c", name: "C", description: "c", toolNames: ["ghost"])
        let result = setup(groups: [stray, duplicate, empty])
        #expect(result.groups.map(\.id) == ["a", "b"])
        #expect(result.groups[0].toolNames == ["list_events"])
        #expect(result.groups[1].toolNames == ["add_event"], "A tool is in at most one group")
    }

    @Test("a request that asks for a choice with no group left doesn't")
    func chooseFirstWithoutGroups() {
        #expect(setup(groups: []).toolUse == .auto)
        #expect(setup(groups: [ToolGroup(id: "a", name: "A", description: "a", toolNames: ["ghost"])]).toolUse == .auto)
    }

    @Test("a required call is never kept with groups")
    func requiredDropsGroups() {
        let result = setup(toolUse: .required(toolNames: ["add_event"]))
        #expect(result.groups.isEmpty)
        #expect(result.toolUse == .required(toolNames: ["add_event"]))
        #expect(result.tools.count == allTools.count, "Every tool stays open")
    }

    @Test(.spec("providers/a-request-tool-with-a-reserved-name-is-dropped"))
    func reservedNamesAreDropped() {
        let sneaky = allTools + [definition("reply"), definition("open_calendar")]
        let result = setup(tools: sneaky)
        #expect(!result.tools.map(\.name).contains("reply"))
        #expect(!result.tools.map(\.name).contains("open_calendar"))
        let rules = OnDeviceToolRules(result)
        #expect(rules.answer(name: "reply", called: []) == .fixed(OnDeviceToolRules.replyResult), "Never shadowed")
    }

    @Test(.spec("providers/a-group-with-a-tool-the-provider-can-t-offer"))
    func aGroupWithAnUntranslatableToolGetsNoOpener() {
        let translated = Set(allTools.map(\.name)).subtracting(["update_event"])
        let (offered, dropped) = setup().offering(translated: translated)
        #expect(offered.groups.map(\.id) == [reminders.id], "The other groups' openers stay")
        #expect(dropped.map(\.group.id) == [calendar.id])
        #expect(dropped.first?.reason == .untranslatableTool)
        #expect(!offered.tools.map(\.name).contains("list_events"), "Its tools aren't offered either")
        #expect(offered.toolUse == .chooseFirst)

        let (none, _) = setup(groups: [calendar]).offering(translated: translated)
        #expect(none.groups.isEmpty)
        #expect(none.toolUse == .auto, "With no opener left the model decides")
    }

    @Test("a group with more tools than can be open gets no opener")
    func aGroupThatNeverFits() {
        let (offered, dropped) = setup(max: 3).offering(translated: Set(allTools.map(\.name)))
        #expect(dropped.map(\.reason) == [.tooManyTools])
        #expect(offered.groups.map(\.id) == [reminders.id])
    }
}

// MARK: Through the provider

@Suite("AppleFoundationModelProvider tool groups")
struct AppleProviderToolGroupTests {
    private func provider(
        script: @escaping @Sendable (ScriptContext) async throws -> Void
    ) -> (AppleFoundationModelProvider, ScriptedSessionFactory) {
        let factory = ScriptedSessionFactory(script: script)
        return (
            AppleFoundationModelProvider(factory: factory, availabilitySource: FixedAvailability(value: .available)),
            factory
        )
    }

    private func request(
        _ messages: [ChatMessage], toolUse: ToolUse = .chooseFirst, turn: UUID = UUID()
    ) -> ChatRequest {
        ChatRequest(
            turnID: turn, messages: messages, tools: allTools, toolUse: toolUse, toolGroups: [calendar, reminders])
    }

    private func collect(_ provider: AppleFoundationModelProvider, _ request: ChatRequest) async throws -> [ChatEvent] {
        var events: [ChatEvent] = []
        for try await event in provider.stream(request) { events.append(event) }
        return events
    }

    private func calls(_ events: [ChatEvent]) -> [ToolCall] {
        events.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }
    }

    @Test("the provider declares groups and passes them, the choice and the room to the session")
    func sessionReceivesTheSetup() async throws {
        let (provider, factory) = provider { $0.say("ok") }
        #expect(provider.capabilities.supportsToolGroups)
        #expect(provider.capabilities.toolGroupOverheadCharacters > 0)
        #expect(provider.capabilities.openerOverheadCharacters > 0)

        _ = try await collect(provider, request([.user("what's on today?")]))

        let made = try #require(factory.made.first)
        #expect(made.setup.groups.map(\.id) == [calendar.id, reminders.id])
        #expect(made.setup.toolUse == .chooseFirst)
        #expect(made.setup.openGroupIDs.isEmpty)
        #expect(made.setup.maxOpenTools == provider.capabilities.maxTools)
    }

    @Test(
        .spec("providers/open-call-answer"), .spec("providers/an-opener-is-never-an-event"),
        .spec("tool-routing/opening-a-plugin"))
    func openingThenCallingGivesOneEvent() async throws {
        let seen = Mutex<[String]>([])
        let (provider, _) = provider { context in
            let calendarOpened = try await context.callTool("open_calendar")
            let remindersOpened = try await context.callTool("open_reminders")
            seen.withLock { $0 = [calendarOpened, remindersOpened] }
            let result = try await context.callTool("add_reminder", .object([:]))
            context.say("Added: \(result)")
        }
        let turn = UUID()
        let first = try await collect(provider, request([.user("remind me to buy milk")], turn: turn))

        let call = try #require(calls(first).first)
        #expect(calls(first).count == 1, "Neither opener reached the consumer")
        #expect(call.name == "add_reminder")
        let result = ToolResultPayload(callID: call.id, name: call.name, content: "done")
        let second = try await collect(
            provider,
            request(
                [.user("remind me to buy milk"), .assistant("", toolCalls: [call]), .tool(result)], toolUse: .auto,
                turn: turn))

        #expect(calls(second).isEmpty, "The model answers after the result, in the same response")
        #expect(
            second.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined().contains("Added: done"))
        #expect(
            seen.withLock { $0 } == [
                "Calendar is open. Its tools are available now.", "Reminders is open. Its tools are available now.",
            ])
    }

    @Test(.spec("providers/replying-without-tools"), .spec("tool-routing/replying-ends-without-a-tool"))
    func replyGivesNoToolEvent() async throws {
        let afterReply = Mutex<String?>(nil)
        let (provider, _) = provider { context in
            let result = try await context.callTool("reply")
            afterReply.withLock { $0 = result }
            // Nothing is offered after replying.
            afterReply.withLock { $0 = ($0 ?? "") + "|" }
            let refused = try await context.callTool("list_events")
            afterReply.withLock { $0 = ($0 ?? "") + refused }
            context.say("Here is a longer poem.")
        }

        let events = try await collect(provider, request([.user("make it longer")]))

        #expect(calls(events).isEmpty)
        #expect(events.contains(.text("Here is a longer poem.")))
        #expect(events.last == .finished(nil))
        #expect(afterReply.withLock { $0 } == OnDeviceToolRules.replyResult + "|There is no tool named list_events.")
    }

    @Test(.spec("providers/a-group-whose-tool-was-called-starts-open"))
    func aResumedRequestStartsWithTheGroupOpen() async throws {
        let call = ToolCall(id: "c1", name: "list_events", arguments: .object([:]))
        let (provider, factory) = provider { $0.say("Nothing today.") }

        _ = try await collect(
            provider,
            request(
                [
                    .user("what's on today?"), .assistant("", toolCalls: [call]),
                    .tool(ToolResultPayload(callID: "c1", name: "list_events", content: "[]")),
                ], toolUse: .auto))

        let made = try #require(factory.made.first)
        #expect(made.setup.openGroupIDs == [calendar.id])
        #expect(made.setup.toolUse == .auto)
    }

    @Test(.spec("providers/a-closed-group-s-tool-is-refused"))
    func aClosedGroupsToolNeverReachesTheConsumer() async throws {
        let told = Mutex<String?>(nil)
        let (provider, _) = provider { context in
            let answer = try await context.callTool("add_reminder")
            told.withLock { $0 = answer }
            context.say("I can't do that.")
        }

        let events = try await collect(provider, request([.user("add a reminder")]))

        #expect(calls(events).isEmpty)
        #expect(told.withLock { $0 } == "There is no tool named add_reminder.")
    }

    @Test(.spec("providers/a-request-tool-with-a-reserved-name-is-dropped"))
    func aRequestToolNamedReplyIsDropped() async throws {
        let (provider, factory) = provider { $0.say("ok") }
        var request = request([.user("hi")])
        request.tools.append(definition("reply"))

        _ = try await collect(provider, request)

        #expect(try #require(factory.made.first).setup.tools.map(\.name).contains("reply") == false)
    }

    @Test(.spec("providers/on-device-provider-keeps-who-said-what"))
    func instructionsHoldTheSystemMessageOnly() async throws {
        let (provider, factory) = provider { $0.say("ok") }

        _ = try await collect(provider, request([.system("Be brief."), .user("hi")]))

        #expect(try #require(factory.made.first).transcript.instructions == "Be brief.")
    }

    @Test("a request with no groups is served as before")
    func noGroups() async throws {
        let (provider, factory) = provider { $0.say("ok") }

        _ = try await collect(provider, ChatRequest(turnID: UUID(), messages: [.user("hi")], tools: allTools))

        let made = try #require(factory.made.first)
        #expect(made.setup.groups.isEmpty)
        #expect(made.tools.count == allTools.count)
        #expect(made.toolUse == .auto)
    }
}
