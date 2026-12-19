import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import SwiftUI
import Synchronization
import Testing
import os

@testable import IBuddyAgent

private struct SearchService: PluginService {
    static let serviceKey: ServiceKey = "knowledge.search"
    let label: String
}

private struct GraphService: PluginService {
    static let serviceKey: ServiceKey = "graph"
}

private func manifest(
    _ id: String, sdk: SemanticVersion = .sdk, provides: [ServiceKey] = [], requires: [ServiceKey] = []
) -> PluginManifest {
    PluginManifest(
        id: id, name: id.capitalized, version: SemanticVersion(1, 0, 0), sdkVersion: sdk,
        summary: "Plugin \(id)", provides: provides, requires: requires)
}

/// Which plugins are enabled. `nil` means all of them.
private final class Enablement: Sendable {
    let ids = Mutex<Set<String>?>(nil)
}

/// A catalog whose plugins get test contexts, with enablement the test can flip.
private final class Harness: Sendable {
    let enablement = Enablement()
    let catalog: PluginCatalog
    let storage: InMemoryStorage

    init(_ registrations: [PluginRegistration], storage: InMemoryStorage = InMemoryStorage()) {
        let enablement = self.enablement
        self.storage = storage
        catalog = PluginCatalog(
            registrations: registrations,
            isEnabled: { id in enablement.ids.withLock { $0?.contains(id) ?? true } },
            makeContext: { manifest, services in
                ServicedContext(base: TestPluginContext(pluginID: manifest.id, storage: storage), services: services)
            })
    }

    func disable(_ id: String) {
        // Read the ids before locking: `entries` asks `isEnabled`, which takes the same lock.
        let everything = Set(catalog.entries.map(\.manifest.id))
        enablement.ids.withLock { current in
            var all = current ?? everything
            all.remove(id)
            current = all
        }
    }

    func enable(_ id: String) {
        enablement.ids.withLock { _ = $0?.insert(id) }
    }
}

/// A test context that resolves services through the catalog's registry.
private struct ServicedContext: PluginContext {
    let base: TestPluginContext
    let services: any ServiceResolving
    var pluginID: String { base.pluginID }
    var storage: any PluginStorage { base.storage }
    var secrets: any SecretStore { base.secrets }
    var permissions: any PermissionsBroker { base.permissions }
    var http: any HTTPClient { base.http }
    var logger: Logger { base.logger }
    func service<Service: PluginService>(_: Service.Type) -> Service? {
        services.resolve(Service.serviceKey) as? Service
    }
}

@Suite("PluginCatalog")
struct PluginCatalogTests {
    // MARK: Registration

    @Test(.spec("plugin-sdk/duplicate-plugin-id-is-rejected"))
    func duplicateIDIsRejected() {
        let first = StubPlugin.registration(manifest("dup.one"))
        let second = StubPlugin.registration(
            PluginManifest(id: "dup.one", name: "Impostor", version: SemanticVersion(2, 0, 0), summary: "Other"))
        let harness = Harness([first, second])

        #expect(harness.catalog.entries.count == 1)
        #expect(harness.catalog.entries.first?.manifest.name == "Dup.One")
        #expect(harness.catalog.problems == [.duplicatePluginID("dup.one", first: "Dup.One", second: "Impostor")])
    }

    @Test("an invalid manifest is reported and not loaded")
    func invalidManifestIsReported() {
        let bad = PluginManifest(id: "Bad Id", name: "Bad", version: SemanticVersion(1, 0, 0), summary: "x")
        let harness = Harness([StubPlugin.registration(bad)])
        #expect(harness.catalog.entries.isEmpty)
        #expect(harness.catalog.problems == [.invalidManifest(plugin: "Bad Id", .invalidID("Bad Id"))])
    }

    @Test("a valid plugin is active")
    func validPluginIsActive() {
        let harness = Harness([StubPlugin.registration(manifest("good.one"))])
        #expect(harness.catalog.state(of: "good.one") == .active)
        #expect(harness.catalog.entries.map(\.state) == [.active])
    }

    @Test("a plugin targeting the next minor SDK version is incompatible and is not loaded")
    func incompatibleSDK() async {
        let future = SemanticVersion(SemanticVersion.sdk.major, SemanticVersion.sdk.minor + 1, 0)
        let harness = Harness([
            StubPlugin.registration(manifest("future.one", sdk: future), tools: [FakeTool(name: "x")])
        ])
        #expect(harness.catalog.state(of: "future.one") == .incompatible(targets: future))
        #expect(await harness.catalog.tools().isEmpty, "An incompatible plugin offers no tools")
        #expect(harness.catalog.plugin("future.one") == nil)
    }

    // MARK: Tool names

    @Test(.spec("plugin-sdk/tool-name-collision"))
    func toolNameCollisionIsQualified() async {
        let harness = Harness([
            StubPlugin.registration(manifest("alpha.notes"), tools: [FakeTool(name: "search")]),
            StubPlugin.registration(manifest("beta.mail"), tools: [FakeTool(name: "search"), FakeTool(name: "send")]),
        ])
        let tools = await harness.catalog.tools()
        let names = tools.map(\.modelName)

        #expect(Set(names).count == names.count, "The model sees distinct names")
        #expect(names.contains("send"), "A name that doesn't collide stays plain")
        let searches = tools.filter { $0.toolID.toolName == "search" }
        #expect(searches.count == 2)
        #expect(Set(searches.map(\.modelName)) == ["alpha_notes_search", "beta_mail_search"])
        #expect(Set(searches.map(\.toolID)).count == 2, "Tool ids stay unique and unqualified")
    }

    @Test("a tool keeps its plain name and its tool id when no other plugin has the same name")
    func plainNamesWhenNoCollision() async {
        let harness = Harness([StubPlugin.registration(manifest("solo.one"), tools: [FakeTool(name: "create")])])
        let tool = await harness.catalog.tools().first
        #expect(tool?.modelName == "create")
        #expect(tool?.toolID == ToolID(pluginID: "solo.one", toolName: "create"))
    }

    // MARK: Enabling

    @Test(.spec("plugin-sdk/disabling-a-plugin"))
    func disablingStopsOfferingTools() async {
        let harness = Harness([
            StubPlugin.registration(manifest("one.a"), tools: [FakeTool(name: "a_tool")]),
            StubPlugin.registration(manifest("two.b"), tools: [FakeTool(name: "b_tool")]),
        ])
        #expect(await harness.catalog.tools().count == 2)

        harness.disable("one.a")

        #expect(harness.catalog.state(of: "one.a") == .disabled)
        #expect(await harness.catalog.tools().map(\.modelName) == ["b_tool"])
    }

    @Test(.spec("plugin-sdk/re-enabling-keeps-plugin-data"))
    func reEnablingKeepsPluginData() async throws {
        let storage = InMemoryStorage()
        let harness = Harness([StubPlugin.registration(manifest("keep.one"))], storage: storage)
        let plugin = try #require(harness.catalog.plugin("keep.one") as? StubPlugin)
        try await plugin.context.storage.set(Data("remembered".utf8), forKey: "note")

        harness.disable("keep.one")
        harness.enable("keep.one")

        let again = try #require(harness.catalog.plugin("keep.one") as? StubPlugin)
        let value = try await again.context.storage.data(forKey: "note")
        #expect(value.flatMap { String(bytes: $0, encoding: .utf8) } == "remembered")
        #expect(harness.catalog.state(of: "keep.one") == .active)
    }

    // MARK: Composition

    @Test(.spec("plugin-composition/required-service-is-resolved"))
    func requiredServiceIsResolved() throws {
        let harness = Harness([
            StubPlugin.registration(
                manifest("provider.a", provides: ["knowledge.search"]), services: [SearchService(label: "from A")]),
            StubPlugin.registration(manifest("user.b", requires: ["knowledge.search"])),
        ])
        let consumer = try #require(harness.catalog.plugin("user.b") as? StubPlugin)
        let service = consumer.context.service(SearchService.self)
        #expect(service?.label == "from A")
        #expect(harness.catalog.state(of: "user.b") == .active)
    }

    @Test(.spec("plugin-composition/missing-provider"))
    func missingProvider() {
        let harness = Harness([StubPlugin.registration(manifest("lonely.b", requires: ["knowledge.search"]))])
        #expect(harness.catalog.state(of: "lonely.b") == .degraded([.missingService("knowledge.search")]))
        #expect(DegradedReason.missingService("knowledge.search").text == "missing service knowledge.search")
    }

    @Test(.spec("plugin-composition/dependency-cycle"))
    func dependencyCycle() {
        let harness = Harness([
            StubPlugin.registration(manifest("loop.a", provides: ["a"], requires: ["b"])),
            StubPlugin.registration(manifest("loop.b", provides: ["b"], requires: ["c"])),
            StubPlugin.registration(manifest("loop.c", provides: ["c"], requires: ["a"])),
            StubPlugin.registration(manifest("outside.d", provides: ["d"])),
        ])
        for id in ["loop.a", "loop.b", "loop.c"] {
            #expect(harness.catalog.state(of: id) == .degraded([.dependencyCycle]), "\(id)")
        }
        #expect(harness.catalog.state(of: "outside.d") == .active, "Plugins outside the cycle are unaffected")
        #expect(DegradedReason.dependencyCycle.text == "dependency cycle")
    }

    @Test("a dependent of a disabled provider is degraded and stays enabled")
    func dependentOfDisabledProviderIsDegraded() {
        let harness = Harness([
            StubPlugin.registration(
                manifest("provider.a", provides: ["knowledge.search"]), services: [SearchService(label: "A")]),
            StubPlugin.registration(manifest("user.b", requires: ["knowledge.search"])),
        ])
        harness.disable("provider.a")
        #expect(
            harness.catalog.state(of: "user.b")
                == .degraded([.providerDisabled("knowledge.search", provider: "provider.a")]))
    }

    @Test(.spec("plugin-composition/provider-re-enabled"))
    func providerReEnabled() throws {
        let harness = Harness([
            StubPlugin.registration(
                manifest("provider.a", provides: ["knowledge.search"]), services: [SearchService(label: "A")]),
            StubPlugin.registration(manifest("user.b", requires: ["knowledge.search"])),
        ])
        let consumer = try #require(harness.catalog.plugin("user.b") as? StubPlugin)

        harness.disable("provider.a")
        #expect(consumer.context.service(SearchService.self) == nil, "Unavailable while the provider is off")

        harness.enable("provider.a")
        #expect(consumer.context.service(SearchService.self)?.label == "A", "Same instance, no restart")
        #expect(harness.catalog.state(of: "user.b") == .active)
    }

    @Test("the dependency graph handles a long chain without a cycle")
    func chainIsNotACycle() {
        let harness = Harness([
            StubPlugin.registration(manifest("c.one", provides: ["x"])),
            StubPlugin.registration(manifest("c.two", provides: ["y"], requires: ["x"])),
            StubPlugin.registration(manifest("c.three", requires: ["y"])),
        ])
        #expect(harness.catalog.entries.map(\.state) == [.active, .active, .active])
    }

    @Test("renderers come from every loaded plugin, including turned-off ones")
    func renderersOfLoadedPlugins() {
        let harness = Harness([
            PluginRegistration(manifest: manifest("cards.on")) { _ in CardPlugin(kind: "on.card") },
            PluginRegistration(manifest: manifest("cards.off")) { _ in CardPlugin(kind: "off.card") },
        ])
        harness.disable("cards.off")

        let kinds = harness.catalog.renderers().flatMap(\.kinds).sorted()

        #expect(kinds == ["off.card", "on.card"], "An earlier answer's card still draws")
    }
}

/// A plugin that only draws one kind of card.
private struct CardPlugin: IBuddyPlugin {
    static let manifest = PluginManifest(
        id: "cards", name: "Cards", version: SemanticVersion(1, 0, 0), summary: "Cards")

    struct Renderer: ResultRenderer {
        let kind: String
        var kinds: Set<String> { [kind] }
        @MainActor func card(for _: IBuddyPluginSDK.Attachment) -> AnyView { AnyView(EmptyView()) }
    }

    let kind: String

    init(context _: any PluginContext) { kind = "" }
    init(kind: String) { self.kind = kind }

    func tools() async -> [any AssistantTool] { [] }
    func renderers() -> [any ResultRenderer] { [Renderer(kind: kind)] }
}
