import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

/// What the agent asks the user when a tool deletes something, and when it only writes.
@Suite("Destructive confirmations")
struct DestructiveConfirmationTests {
    private func request(for effect: ToolEffect) async throws -> ConfirmationRequest {
        let tool = FakeTool(name: "change_thing", effect: effect, summary: "Change the thing?")
        let presenter = RecordingConfirmationPresenter()
        let provider = MockProvider(responses: [
            .toolCall(name: "change_thing", arguments: .object([:])), .text("Done."),
        ])
        let orchestrator = makeOrchestrator(catalog: makeCatalog([tool]), provider: provider, confirmations: presenter)

        _ = try await orchestrator.run(TurnRequest(messages: [.user("change it")])).collectAll()

        return try #require(presenter.requests.first, "The user was asked")
    }

    @Test(.spec("confirmations/a-delete-confirmation-is-marked"))
    func aDeleteConfirmationIsMarked() async throws {
        let request = try await request(for: .destructive)

        #expect(request.isDestructive, "The approve button says Delete, in the destructive style")
        #expect(!request.allowsAlwaysAllow, "No 'always allow' is offered for a delete")
    }

    @Test(.spec("confirmations/a-write-confirmation-is-not-marked"))
    func aWriteConfirmationIsNotMarked() async throws {
        let request = try await request(for: .write)

        #expect(!request.isDestructive, "The usual approve button")
        #expect(request.allowsAlwaysAllow, "and 'always allow' is still offered for a write")
    }
}
