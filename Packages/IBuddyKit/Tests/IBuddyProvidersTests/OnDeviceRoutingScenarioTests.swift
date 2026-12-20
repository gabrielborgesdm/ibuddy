import Foundation
import IBuddyCore
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyProviders

/// The routing scenarios of the spec, through the real on-device provider with a scripted session.
///
/// The script plays the model: it opens a plugin, calls a tool or replies, as each scenario says the model does.
/// What these tests show is what the provider offers and does with each choice. Which choice a real model makes
/// for a sentence is measured by the evals on the device model.
@Suite("On-device routing scenarios")
struct OnDeviceRoutingScenarioTests {
    private func definition(_ name: String) -> ToolDefinition {
        ToolDefinition(
            name: name, description: name, parameters: .object(properties: [:], required: [], description: nil))
    }

    private let calendar = ToolGroup(
        id: "ibuddy.calendar", name: "Calendar", description: "Read your calendar, and add events.",
        toolNames: ["list_events", "add_event"])
    private let reminders = ToolGroup(
        id: "ibuddy.reminders", name: "Reminders", description: "Read your reminders, and add new ones.",
        toolNames: ["list_reminders", "add_reminder"])

    private func provider(
        script: @escaping @Sendable (ScriptContext) async throws -> Void
    ) -> (AppleFoundationModelProvider, ScriptedSessionFactory) {
        let factory = ScriptedSessionFactory(script: script)
        return (
            AppleFoundationModelProvider(factory: factory, availabilitySource: FixedAvailability(value: .available)),
            factory
        )
    }

    private func ask(
        _ provider: AppleFoundationModelProvider, _ messages: [ChatMessage], toolUse: ToolUse = .chooseFirst
    ) async throws -> [ChatEvent] {
        let request = ChatRequest(
            turnID: UUID(), messages: messages,
            tools: (calendar.toolNames + reminders.toolNames).map(definition), toolUse: toolUse,
            toolGroups: [calendar, reminders])
        var events: [ChatEvent] = []
        for try await event in provider.stream(request) { events.append(event) }
        return events
    }

    private func calls(_ events: [ChatEvent]) -> [String] {
        events.compactMap { if case .toolCall(let call) = $0 { call.name } else { nil } }
    }

    private func text(_ events: [ChatEvent]) -> String {
        events.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    /// The first thing the model is offered: every opener and `reply`, and no tool of a plugin.
    private func firstStep(_ factory: ScriptedSessionFactory) throws -> OnDeviceToolRules.Step {
        let made = try #require(factory.made.first)
        #expect(made.setup.toolUse == .chooseFirst)
        return OnDeviceToolRules(made.setup).step(called: [])
    }

    private func listedToday() -> [ChatMessage] {
        let call = ToolCall(id: "c1", name: "list_events", arguments: .object([:]))
        return [
            .user("what's on my calendar today?"), .assistant("", toolCalls: [call]),
            .tool(ToolResultPayload(callID: "c1", name: "list_events", content: "[]")), .assistant("Nothing today."),
        ]
    }

    // MARK: Opening a plugin, and calling its tool

    @Test(.spec("tool-routing/a-request-in-another-language-finds-its-plugin"))
    func aRequestInAnotherLanguageFindsItsPlugin() async throws {
        let cases = [
            ("Quais são meus compromissos nessa semana?", "open_calendar", "list_events"),
            ("Pon huevos en la lista de la compra", "open_reminders", "add_reminder"),
            ("Erinnere mich morgen an den Zahnarzt", "open_reminders", "add_reminder"),
        ]
        for (message, opener, tool) in cases {
            let (provider, factory) = provider { context in
                _ = try await context.callTool(opener)
                _ = try await context.callTool(tool)
            }
            let events = try await ask(provider, [.user(message)])
            let step = try firstStep(factory)
            #expect(step.openers == [calendar.id, reminders.id], "Both plugins can be opened for: \(message)")
            #expect(calls(events) == [tool], "\(message)")
        }
    }

    @Test(.spec("tool-routing/an-indirect-request-finds-its-plugin"))
    func anIndirectRequestFindsItsPlugin() async throws {
        let (provider, factory) = provider { context in
            _ = try await context.callTool("open_calendar")
            _ = try await context.callTool("list_events")
        }
        let events = try await ask(provider, [.user("am I free Friday afternoon?")])
        #expect(try firstStep(factory).openers.contains(calendar.id))
        #expect(calls(events) == ["list_events"], "The calendar is read before an answer")
    }

    @Test(.spec("tool-routing/the-model-calls-the-tool-instead-of-inventing-events"))
    func theModelCallsTheToolBeforeAnswering() async throws {
        let (provider, factory) = provider { context in
            _ = try await context.callTool("open_calendar")
            _ = try await context.callTool("list_events")
            context.say("These are your events.")
        }
        let events = try await ask(provider, [.user("Quais são meus compromissos nessa semana?")])
        #expect(try firstStep(factory).mode == .required, "The first response is a choice, not an answer")
        let call = try #require(events.firstIndex { if case .toolCall = $0 { true } else { false } })
        let firstText = events.firstIndex { if case .text = $0 { true } else { false } }
        #expect(firstText.map { call < $0 } ?? true, "The tool is called before any text")
        #expect(calls(events) == ["list_events"])
    }

    @Test(.spec("tool-routing/an-earlier-refusal-doesn-t-repeat"))
    func anEarlierRefusalDoesNotRepeat() async throws {
        let refusals: [ChatMessage] = [
            .user("what's on my calendar?"), .assistant("I can't access your calendar."),
            .user("check again"), .assistant("Sorry, I can't access your calendar."),
            .user("what's on my calendar today?"),
        ]
        let (provider, factory) = provider { context in
            _ = try await context.callTool("open_calendar")
            _ = try await context.callTool("list_events")
        }
        let events = try await ask(provider, refusals)
        let step = try firstStep(factory)
        #expect(step.openers.contains(calendar.id) && step.mode == .required, "The earlier answers change nothing")
        #expect(calls(events) == ["list_events"])
    }

    @Test(.spec("tool-routing/a-follow-up-after-a-listing-reads-the-calendar-again"))
    func aFollowUpAfterAListingReadsTheCalendarAgain() async throws {
        let (provider, factory) = provider { context in
            _ = try await context.callTool("open_calendar")
            _ = try await context.callTool("list_events")
        }
        let events = try await ask(provider, listedToday() + [.user("and tomorrow?")])
        let made = try #require(factory.made.first)
        #expect(made.setup.openGroupIDs.isEmpty, "Calendar starts closed, because the call was before this message")
        #expect(OnDeviceToolRules(made.setup).step(called: []).openers.contains(calendar.id))
        #expect(calls(events) == ["list_events"])
    }

    @Test(.spec("tool-routing/adding-takes-one-call"))
    func addingTakesOneCall() async throws {
        let (provider, factory) = provider { context in
            _ = try await context.callTool("open_reminders")
            _ = try await context.callTool("add_reminder")
        }
        let events = try await ask(provider, [.user("Me lembra de comprar leite amanhã")])
        #expect(try firstStep(factory).openers.contains(reminders.id))
        #expect(calls(events) == ["add_reminder"], "One call reaches the agent, which asks for confirmation")
    }

    // MARK: Replying without a plugin

    /// A script that replies with `answer`, and what the model was told when it tried a tool afterwards.
    private func replying(_ answer: String) -> @Sendable (ScriptContext) async throws -> Void {
        { context in
            _ = try await context.callTool("reply")
            context.say(answer)
        }
    }

    @Test(.spec("tool-routing/small-talk-needs-no-tool"))
    func smallTalkNeedsNoTool() async throws {
        let (provider, factory) = provider(script: replying("You're welcome!"))
        let events = try await ask(provider, [.user("thanks!")])
        #expect(try firstStep(factory).offersReply)
        #expect(calls(events).isEmpty)
        #expect(text(events) == "You're welcome!")
    }

    @Test(.spec("tool-routing/thanks-after-a-listing-calls-no-tool"))
    func thanksAfterAListingCallsNoTool() async throws {
        let (provider, factory) = provider(script: replying("De nada!"))
        let events = try await ask(provider, listedToday() + [.user("valeu!")])
        let made = try #require(factory.made.first)
        #expect(made.setup.openGroupIDs.isEmpty, "Calendar is closed again for the new message")
        #expect(calls(events).isEmpty)
        #expect(text(events) == "De nada!")
    }

    @Test(.spec("tool-routing/a-photo-with-no-text"))
    func aPhotoWithNoText() async throws {
        let photo = ImageInput(filename: "Photo 1", mediaType: "image/jpeg", data: Data([1, 2, 3]))
        let message = ChatMessage(role: .user, content: "", parts: [.image(photo)])
        let (provider, _) = provider(script: replying("It is a photo of a dog."))
        let events = try await ask(provider, [message])
        #expect(calls(events).isEmpty)
        #expect(text(events) == "It is a photo of a dog.")
    }

    @Test(.spec("tool-routing/a-request-about-the-conversation-uses-no-plugin"))
    func aRequestAboutTheConversationUsesNoPlugin() async throws {
        let (provider, _) = provider(script: replying("A much longer poem, in four verses."))
        let events = try await ask(
            provider,
            [.user("write a poem"), .assistant("Roses are red."), .user("Okay, I needed this to be 4 times longer")])
        #expect(calls(events).isEmpty)
        #expect(text(events) == "A much longer poem, in four verses.")
    }

    @Test(.spec("tool-routing/a-vague-follow-up-isn-t-turned-into-a-reminder"))
    func aVagueFollowUpIsNotTurnedIntoAReminder() async throws {
        let told = Mutex<[String]>([])
        let (provider, _) = provider { context in
            // A model that went for a reminder without opening Reminders is told there is no such tool.
            told.withLock { $0.append("") }
            let refused = try await context.callTool("add_reminder")
            told.withLock { $0[0] = refused }
            _ = try await context.callTool("reply")
            context.say("A shorter poem.")
        }
        for message in ["I need you to make it shorter", "Preciso que isso fique quatro vezes maior"] {
            told.withLock { $0 = [] }
            let events = try await ask(
                provider, [.user("write a poem"), .assistant("Roses are red."), .user(message)])
            #expect(calls(events).isEmpty, "No Reminders tool reached the agent for: \(message)")
            #expect(told.withLock { $0 } == ["There is no tool named add_reminder."])
            #expect(text(events) == "A shorter poem.")
        }
    }
}
