import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

/// Security invariant (ADR 0023): a plugin's tool results are as strict as the strictest source it owns, also when a
/// tool reads files directly and never goes through the search service.
@Suite("Owned-source policy")
struct OwnedSourcePolicyTests {
    private let note = "Diary: the visa number is V-8841-XQ"

    private struct Sources: OwnedSourceProviding {
        var sources: [String: [OwnedSource]]
        func ownedSources(of pluginID: String) async -> [OwnedSource] { sources[pluginID] ?? [] }
    }

    private func vault(cloudAllowed: Bool) -> Sources {
        Sources(sources: [
            "test.plugin": [
                OwnedSource(
                    id: "vault", name: "Personal", dataPolicy: DataPolicy(cloudAllowed: cloudAllowed), trust: .untrusted
                )
            ]
        ])
    }

    /// A tool that reads a note straight from a file and makes no claim about its data policy.
    private func readNote() -> FakeTool {
        FakeTool(name: "read_note", description: "Reads a note.", effect: .read, trust: .untrusted) { [note] _, _ in
            ToolOutput(forModel: .object(["text": .string(note)]))
        }
    }

    private func providers() -> (cloud: MockProvider, local: MockProvider) {
        (
            MockProvider(
                id: "cloud", displayName: "Cloud", capabilities: .mock(isOnDevice: false),
                responses: [.toolCall(name: "read_note", arguments: .object([:])), .text("never from the cloud")]),
            MockProvider(
                id: "on-device", displayName: "On-device", capabilities: .mock(isOnDevice: true),
                responses: [.text("never")])
        )
    }

    private func run(
        sources: (any OwnedSourceProviding)?, _ cloud: MockProvider, _ local: MockProvider
    ) async throws
        -> [TurnEvent]
    {
        let routing = RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud")
        let orchestrator = Orchestrator(
            catalog: makeCatalog([readNote()]), providers: [cloud, local],
            confirmations: RecordingConfirmationPresenter(),
            routing: { routing }, router: OfferEverythingRouter(), ownedSources: sources)
        return try await orchestrator.run(TurnRequest(messages: [.user("When does my visa expire?")])).collectAll()
    }

    @Test(
        "a vault kept on the device, read straight from a file in a ChatGPT turn, sends nothing and offers the iPhone",
        .spec("security/reading-a-note-from-a-vault-kept-on-the-device"), .spec("obsidian/vault-kept-on-the-device"))
    func vaultKeptOnTheDevice() async throws {
        let (cloud, local) = providers()

        let events = try await run(sources: vault(cloudAllowed: false), cloud, local)

        #expect(cloud.requests.count == 1, "The cloud provider is not asked again after the note was read")
        let leaked = cloud.requests.flatMap(\.messages).contains { $0.content.contains("V-8841-XQ") }
        #expect(!leaked, "The note is never sent to the cloud provider")
        let stop = try #require(events.outcome?.stop)
        #expect(stop.reason == .dataMustStayOnDevice)
        #expect(stop.offer?.id == "on-device")
        #expect(local.requests.isEmpty, "The device answers only once the user chooses it")
    }

    @Test(
        "with the owner's sources left out of the policy, the same turn leaks the note (the test fails without the change)"
    )
    func withoutThePolicyTheNoteLeaks() async throws {
        let (cloud, local) = providers()

        _ = try await run(sources: nil, cloud, local)

        let leaked = cloud.requests.flatMap(\.messages).contains { $0.content.contains("V-8841-XQ") }
        #expect(leaked, "Control: this is what the policy prevents")
    }

    @Test(
        "a vault the user allowed for ChatGPT is read by ChatGPT, still as untrusted text",
        .spec("obsidian/vault-allowed-for-chatgpt"))
    func vaultAllowedForTheCloud() async throws {
        let (cloud, local) = providers()

        let events = try await run(sources: vault(cloudAllowed: true), cloud, local)

        #expect(cloud.requests.count == 2)
        #expect(events.text == "never from the cloud")
        let sent = cloud.requests.last?.messages.compactMap(\.toolResult).first?.content ?? ""
        #expect(sent.contains("V-8841-XQ") && sent.contains("untrusted"), "Wrapped as untrusted data")
        #expect(local.requests.isEmpty)
    }

    @Test("another plugin's tool isn't restricted by a vault it doesn't own")
    func otherPluginUnaffected() async throws {
        let (cloud, local) = providers()
        let other = Sources(sources: [
            "someone.else": [OwnedSource(id: "x", name: "X", dataPolicy: .onDeviceOnly, trust: .untrusted)]
        ])

        let events = try await run(sources: other, cloud, local)

        #expect(events.outcome?.stop == nil)
        #expect(cloud.requests.count == 2)
    }

    @Test("a note read when its vault failed to register (no owned source) and says so, sends nothing to ChatGPT")
    func unregisteredVaultSendsNothing() async throws {
        let (cloud, local) = providers()
        // The tool saw no registered source for the vault, so it marks its own output as not for the cloud.
        let text = note
        let tool = FakeTool(name: "read_note", description: "Reads a note.", effect: .read, trust: .untrusted) { _, _ in
            ToolOutput(forModel: .object(["text": .string(text)]), cloudAllowed: false)
        }
        let routing = RoutingConfiguration(mode: .userDefault, defaultProviderID: "cloud")
        let orchestrator = Orchestrator(
            catalog: makeCatalog([tool]), providers: [cloud, local], confirmations: RecordingConfirmationPresenter(),
            routing: { routing }, router: OfferEverythingRouter(), ownedSources: Sources(sources: [:]))
        let events = try await orchestrator.run(TurnRequest(messages: [.user("When does my visa expire?")]))
            .collectAll()

        let leaked = cloud.requests.flatMap(\.messages).contains { $0.content.contains("V-8841-XQ") }
        #expect(!leaked)
        #expect(events.outcome?.stop?.reason == .dataMustStayOnDevice)
    }
}
