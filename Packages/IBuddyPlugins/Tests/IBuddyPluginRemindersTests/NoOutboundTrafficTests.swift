import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyPluginReminders

@Suite("Privacy: no outbound traffic")
struct NoOutboundTrafficTests {
    /// The app as it ships in M0: the on-device model and a local plugin, with the real HTTP client pointed at
    /// a session that records everything it is asked to send.
    private func rig(recorder: StubNetwork.Recorder, responses: [MockResponse]) throws -> Orchestrator {
        let http = URLSessionHTTPClient(session: StubNetwork.session(recorder: recorder))
        let store = FakeReminderStore(reminders: [reminder("Call mum", due: "2026-12-10T18:00:00Z")])
        let catalog = PluginCatalog(
            registrations: [RemindersPlugin.registration(store: store)],
            makeContext: { manifest, _ in
                TestPluginContext(
                    pluginID: manifest.id, permissions: FakePermissions(whenAsked: .grant), http: http)
            })
        let suite = "ibuddy-privacy-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = UserMemory(defaults: defaults)
        memory.setName("Ana")
        memory.setHomeCity("Lisbon")
        return Orchestrator(
            catalog: catalog, provider: MockProvider(responses: responses),
            confirmations: RecordingConfirmationPresenter(),
            context: ContextAssembler(
                catalog: catalog, memory: memory, preferences: UserPreferences(defaults: defaults)),
            router: OfferEverythingRouter())
    }

    @Test(.spec("security/no-outbound-traffic-without-configured-services"))
    func noOutboundTraffic() async throws {
        let recorder = StubNetwork.Recorder()
        let orchestrator = try rig(
            recorder: recorder,
            responses: [
                .toolCall(name: "list_reminders", arguments: .object([:])), .text("You have one reminder."),
                .toolCall(name: "add_reminder", arguments: .object(["title": .string("Buy milk")])),
                .text("Added."),
            ])

        for prompt in ["what's on my reminders?", "remind me to buy milk"] {
            let request = TurnRequest(messages: [.user(prompt)], context: toolContext())
            for try await _ in await orchestrator.run(request) {}
        }

        #expect(recorder.requests.isEmpty, "A turn with the on-device model and Reminders sends nothing anywhere")
    }

    @Test("the recorder does see a request when a plugin makes one")
    func recorderSeesRequests() async throws {
        let recorder = StubNetwork.Recorder()
        let http = URLSessionHTTPClient(session: StubNetwork.session(recorder: recorder))

        _ = try await http.send(URLRequest(url: try #require(URL(string: "https://example.com/"))))

        #expect(recorder.requests.count == 1, "The check above would notice traffic")
    }
}
