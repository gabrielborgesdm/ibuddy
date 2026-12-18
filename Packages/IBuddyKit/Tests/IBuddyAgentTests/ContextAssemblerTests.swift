import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

@Suite("Context assembly")
struct ContextAssemblerTests {
    /// 10 December 2026, 22:05 in Lisbon.
    private let now = Date(timeIntervalSince1970: 1_796_940_300)
    private let lisbon = TimeZone(identifier: "Europe/Lisbon") ?? .gmt

    private func memory(name: String? = nil, city: String? = nil) throws -> UserMemory {
        let suite = "context-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let memory = UserMemory(defaults: defaults)
        memory.setName(name)
        memory.setHomeCity(city)
        return memory
    }

    private func preferences(consent: Bool = true) throws -> UserPreferences {
        let suite = "context-prefs-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let preferences = UserPreferences(defaults: defaults)
        preferences.memoryCloudConsent = consent
        return preferences
    }

    /// Runs one turn and returns the system message the provider received.
    private func systemMessage(
        memory: UserMemory? = nil, preferences: UserPreferences? = nil, onDevice: Bool = true,
        catalog: PluginCatalog = makeCatalog([])
    ) async throws -> String {
        let provider = MockProvider(capabilities: .mock(isOnDevice: onDevice), responses: [.text("ok")])
        let assembler = ContextAssembler(catalog: catalog, memory: memory, preferences: preferences)
        let orchestrator = makeOrchestrator(
            catalog: catalog, provider: provider, confirmations: RecordingConfirmationPresenter(), context: assembler)
        let context = ToolContext(
            date: now, timeZone: lisbon, locale: Locale(identifier: "pt_PT"), conversationID: UUID())
        _ = try await orchestrator.run(TurnRequest(messages: [.user("hi")], context: context)).collectAll()
        let first = try #require(provider.requests.first?.messages.first)
        #expect(first.role == .system, "The context is the first message of the request")
        return first.content
    }

    @Test(.spec("agent/relative-dates-resolve-against-today"))
    func relativeDatesResolveAgainstToday() async throws {
        let text = try await systemMessage()
        #expect(text.contains("2026-12-10"), "The current date is in the request")
        #expect(text.contains("22:05"), "…and the time")
        #expect(text.contains("Europe/Lisbon"), "…and the time zone")
        #expect(text.contains("pt_PT"), "…and the locale")
        #expect(text.contains("Thursday"), "…and the weekday, so 'tomorrow' resolves")
    }

    @Test(.spec("user-memory/name-used-in-context"))
    func nameUsedInContext() async throws {
        let text = try await systemMessage(memory: try memory(name: "Gabriel"))
        #expect(text.contains("Gabriel"))
        #expect(text.contains(ContextAssembler.profileHeading))
    }

    @Test("both facts are included when set, and only the set ones")
    func onlySetFactsAreIncluded() async throws {
        let both = try await systemMessage(memory: try memory(name: "Gabriel", city: "Faro"))
        #expect(both.contains("Gabriel") && both.contains("Faro"))
        let cityOnly = try await systemMessage(memory: try memory(city: "Porto"))
        #expect(cityOnly.contains("Porto"))
        #expect(!cityOnly.localizedCaseInsensitiveContains("name:"), "An unset name is not mentioned")
    }

    @Test(.spec("user-memory/unset-facts-are-omitted"))
    func unsetFactsAreOmitted() async throws {
        let text = try await systemMessage(memory: try memory())
        #expect(!text.contains(ContextAssembler.profileHeading), "No profile section")
    }

    @Test(.spec("user-memory/profile-excluded-from-cloud"))
    func profileExcludedFromCloud() async throws {
        let facts = try memory(name: "Gabriel", city: "Faro")
        let blocked = try await systemMessage(
            memory: facts, preferences: try preferences(consent: false), onDevice: false)
        #expect(!blocked.contains("Gabriel") && !blocked.contains("Faro"), "The request contains no profile facts")
        #expect(!blocked.contains(ContextAssembler.profileHeading))
        #expect(
            blocked.contains("2026-12-10"), "The rest of the context is still sent: the turn isn't forced on-device")
    }

    @Test("profile facts still go to a cloud provider when the user allows it")
    func profileSentToCloudWhenAllowed() async throws {
        let facts = try memory(name: "Gabriel")
        let allowed = try await systemMessage(
            memory: facts, preferences: try preferences(consent: true), onDevice: false)
        #expect(allowed.contains("Gabriel"))
    }

    @Test("disallowing cloud memory doesn't affect the on-device model")
    func onDeviceKeepsProfileWithoutCloudConsent() async throws {
        let facts = try memory(name: "Gabriel")
        let text = try await systemMessage(memory: facts, preferences: try preferences(consent: false), onDevice: true)
        #expect(text.contains("Gabriel"))
    }

    @Test("context supplied by an enabled plugin is included")
    func pluginContextIsIncluded() async throws {
        let manifest = PluginManifest(
            id: "ctx.plugin", name: "Ctx", version: SemanticVersion(1, 0, 0), summary: "Supplies context")
        let catalog = PluginCatalog(
            registrations: [StubPlugin.registration(manifest, contextText: "Open tasks: 3")],
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })

        let text = try await systemMessage(catalog: catalog)

        #expect(text.contains("Open tasks: 3"))
    }

    @Test("context from a plugin that is turned off is not included")
    func disabledPluginContextIsNotIncluded() async throws {
        let manifest = PluginManifest(
            id: "ctx.off", name: "Off", version: SemanticVersion(1, 0, 0), summary: "Supplies context")
        let catalog = PluginCatalog(
            registrations: [StubPlugin.registration(manifest, contextText: "Open tasks: 3")],
            isEnabled: { _ in false },
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })

        let text = try await systemMessage(catalog: catalog)

        #expect(!text.contains("Open tasks"))
    }
}
