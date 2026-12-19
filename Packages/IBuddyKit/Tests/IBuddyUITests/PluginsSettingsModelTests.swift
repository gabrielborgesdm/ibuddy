import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyUI

@Suite("PluginsSettingsModel")
@MainActor
struct PluginsSettingsModelTests {
    private let preferences: UserPreferences
    private let service = ServiceKey("test.notes-index")

    init() throws {
        let suite = "ui-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        preferences = UserPreferences(defaults: defaults)
    }

    private func manifest(
        _ id: String, name: String? = nil, sdk: SemanticVersion = .sdk, permissions: [SystemPermission] = [],
        provides: [ServiceKey] = [], requires: [ServiceKey] = []
    ) -> PluginManifest {
        PluginManifest(
            id: id, name: name ?? id.capitalized, version: SemanticVersion(1, 0, 0), sdkVersion: sdk,
            summary: "Does \(id) things.", permissions: permissions, provides: provides, requires: requires)
    }

    private func model(
        _ registrations: [PluginRegistration], permissions: any PermissionsBroker = FakePermissions()
    ) -> PluginsSettingsModel {
        let preferences = self.preferences
        let catalog = PluginCatalog(
            registrations: registrations, isEnabled: { preferences.isPluginEnabled($0) },
            makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })
        return PluginsSettingsModel(catalog: catalog, preferences: preferences, permissions: permissions)
    }

    @Test(.spec("plugin-sdk/valid-plugin-is-listed"))
    func validPluginIsListed() async throws {
        let model = model([StubPlugin.registration(manifest("notes", name: "Notes"))])

        await model.refresh()

        let row = try #require(model.rows.first)
        #expect(row.name == "Notes")
        #expect(row.summary == "Does notes things.")
        #expect(row.isEnabled)
        #expect(row.status == .active)
    }

    @Test(.spec("plugin-sdk/incompatible-sdk-version-is-rejected"))
    func incompatibleSDKVersionIsRejected() async throws {
        let future = SemanticVersion(SemanticVersion.sdk.major, SemanticVersion.sdk.minor + 1, 0)
        let model = model([StubPlugin.registration(manifest("futuristic", sdk: future))])

        await model.refresh()

        let row = try #require(model.rows.first)
        #expect(row.status == .incompatible(targets: future), "Settings shows it as incompatible")
        #expect(!row.canToggle)
    }

    @Test(.spec("plugin-composition/provider-disabled"))
    func providerDisabled() async throws {
        let provider = StubPlugin.registration(
            manifest("indexer", provides: [service]), services: [StubService(label: "index")])
        let consumer = StubPlugin.registration(manifest("search", requires: [service]))
        let model = model([provider, consumer])
        await model.refresh()
        #expect(model.rows.map(\.status) == [.active, .active])

        await model.setEnabled(false, for: "indexer")

        let search = try #require(model.rows.first { $0.id == "search" })
        #expect(search.isEnabled, "The plugin that needs the service stays enabled")
        #expect(
            search.status == .degraded([.providerDisabled(service, provider: "indexer")]),
            "…and Settings explains what is missing")
        #expect(model.rows.first { $0.id == "indexer" }?.status == .disabled)

        await model.setEnabled(true, for: "indexer")
        #expect(model.rows.map(\.status) == [.active, .active], "Turning the provider back on restores the plugin")
    }

    @Test("turning a plugin off is remembered, and keeps its row")
    func togglingIsRemembered() async throws {
        let model = model([StubPlugin.registration(manifest("notes"))])

        await model.setEnabled(false, for: "notes")

        #expect(!preferences.isPluginEnabled("notes"))
        let row = try #require(model.rows.first)
        #expect(!row.isEnabled)
        #expect(row.status == .disabled)
    }

    @Test("a plugin shows the permissions it uses and whether they are granted")
    func permissionStatus() async throws {
        let permissions = FakePermissions(statuses: [.reminders: .denied, .location: .granted])
        let model = model(
            [StubPlugin.registration(manifest("trips", permissions: [.reminders, .location]))],
            permissions: permissions)

        await model.refresh()

        let row = try #require(model.rows.first)
        #expect(
            row.permissions.map(\.permission) == [.reminders, .location])
        #expect(row.permissions.map(\.status) == [.denied, .granted])
    }

    @Test("always-allowed tools are listed per plugin and can be revoked")
    func alwaysAllowedToolsCanBeRevoked() async throws {
        let allowed = ToolID(pluginID: "notes", toolName: "add_note")
        preferences.setAlwaysAllowed(true, for: allowed)
        preferences.setAlwaysAllowed(true, for: ToolID(pluginID: "other", toolName: "send"))
        let model = model([StubPlugin.registration(manifest("notes"))])
        await model.refresh()
        #expect(model.rows.first?.alwaysAllowed.map(\.tool) == [allowed], "Only this plugin's tools")

        await model.revokeAlwaysAllow(allowed)

        #expect(model.rows.first?.alwaysAllowed.isEmpty == true)
        #expect(!preferences.alwaysAllowedTools.contains(allowed))
    }
}
