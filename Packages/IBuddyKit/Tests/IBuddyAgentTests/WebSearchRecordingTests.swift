import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

@Suite("Web search in a saved conversation")
struct WebSearchRecordingTests {
    private struct Rig {
        let stack: PersistenceStack
        let provider: MockProvider
        let runner: ConversationTurnRunner
        let conversationID: UUID
        var store: ConversationStore { stack.conversations }

        func send(_ text: String) async throws -> [TurnEvent] {
            try await runner.run(TurnInput(conversationID: conversationID, text: text)).collectAll()
        }

        func saved() async throws -> [StoredMessage] { try await store.messages(in: conversationID) }
    }

    private func rig(
        _ responses: [MockResponse], tools: [any AssistantTool] = [],
        presenter: any ConfirmationPresenter = RecordingConfirmationPresenter(),
        alwaysAllow: any AlwaysAllowStore = NoAlwaysAllow()
    ) async throws -> Rig {
        let stack = try PersistenceStack(storeURL: nil)
        let provider = MockProvider(
            capabilities: .mock(isOnDevice: false, supportsWebSearch: true), responses: responses)
        let orchestrator = makeOrchestrator(
            catalog: makeCatalog(tools), provider: provider, confirmations: presenter, alwaysAllow: alwaysAllow)
        let conversation = try await stack.conversations.createConversation()
        return Rig(
            stack: stack, provider: provider,
            runner: ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator),
            conversationID: conversation.id)
    }

    @Test(.spec("security/searched-answer-taints-the-next-turn"))
    func searchedAnswerTaintsTheNextTurn() async throws {
        let preferences = try makeUserPreferences()
        preferences.setAlwaysAllowed(true, for: ToolID(pluginID: "test.plugin", toolName: "create_reminder"))
        let reminder = createReminder()
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let rig = try await rig(
            [.searchThenCitedAnswer, .toolCall(name: "create_reminder", arguments: .object([:])), .text("Added.")],
            tools: [reminder], presenter: presenter, alwaysAllow: preferences)

        _ = try await rig.send("What's the latest iOS?")
        let answer = try #require(try await rig.saved().last)
        #expect(answer.containsUntrusted, "The searched answer is saved as untrusted")
        #expect(answer.sources.map(\.url.host) == ["www.apple.com"])

        _ = try await rig.send("Remind me to update")

        #expect(presenter.requests.count == 1, "The always-allowed write is confirmed anyway")
        #expect(presenter.requests.first?.reason == .untrustedContent)
        #expect(rig.provider.requests[1].messages.contains { $0.containsUntrusted }, "The history carries the mark")
        #expect(reminder.calls.count == 1)
    }

    @Test("sources go on the turn's last answer with text, gathered across a tool call")
    func sourcesOnTheLastAnswer() async throws {
        var script = MockResponse.searchCitationToolCitation
        script[0] = MockResponse(
            steps: script[0].steps.map { step in
                if case .toolCall(_, let arguments) = step {
                    .toolCall(name: "create_reminder", arguments: arguments)
                } else {
                    step
                }
            })
        let rig = try await rig(
            script, tools: [createReminder()],
            presenter: RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)]))

        _ = try await rig.send("When is the next eclipse? Remind me.")

        let saved = try await rig.saved()
        #expect(saved.map(\.role) == [.user, .assistant, .tool, .assistant])
        #expect(saved[1].sources.isEmpty, "The first part of the answer keeps none")
        #expect(saved[3].sources.map(\.url.host) == ["science.nasa.gov", "www.timeanddate.com"])
        #expect(saved.dropFirst().allSatisfy { $0.containsUntrusted }, "Everything after the search is marked")
    }

    @Test("a turn stopped mid-search keeps its words, marked untrusted, with the sources so far")
    func stoppedMidSearch() async throws {
        let gate = Gate()
        let rig = try await rig([
            MockResponse.searchThenCitedAnswer.followed(
                by: MockResponse(steps: [.webSearch(.started), .until { await gate.wait() }, .text("never")]))
        ])
        let stream = rig.runner.run(TurnInput(conversationID: rig.conversationID, text: "go"))
        let reader = Task {
            for try await event in stream {
                if case .citation = event { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        _ = try? await reader.value
        await gate.open()

        var saved: [StoredMessage] = []
        for _ in 0..<300 {
            saved = try await rig.saved()
            if saved.last?.status == .stopped { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let answer = try #require(saved.last)
        #expect(answer.status == .stopped)
        #expect(answer.content.hasPrefix("The latest released version is **iOS 27.3**."))
        #expect(answer.containsUntrusted)
        #expect(answer.sources.map(\.url.host) == ["www.apple.com"])
    }

    @Test("a turn that ends in a stop card keeps its sources on the stopped answer")
    func stopCardKeepsSources() async throws {
        let rig = try await rig([MockResponse.searchThenCitedAnswer.followed(by: .failure(.rateLimited))])

        let events = try await rig.send("go")

        #expect(events.outcome?.stop != nil, "The turn ends in a stop card")
        let answer = try #require(try await rig.saved().last { $0.role == .assistant && !$0.content.isEmpty })
        #expect(answer.status == .stopped)
        #expect(answer.sources.map(\.url.host) == ["www.apple.com"])
    }

    @Test("a turn that searched but wrote nothing saves no sources")
    func noTextNoSources() async throws {
        let rig = try await rig([MockResponse.search("nothing")])

        _ = try await rig.send("go")

        let saved = try await rig.saved()
        #expect(saved.allSatisfy { $0.sources.isEmpty })
    }
}
