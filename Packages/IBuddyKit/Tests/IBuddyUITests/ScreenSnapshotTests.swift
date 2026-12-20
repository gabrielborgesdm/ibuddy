#if os(iOS)
    import IBuddyAgent
    import IBuddyCore
    import IBuddyPluginSDK
    import IBuddyServices
    import IBuddyTestSupport
    import SnapshotTesting
    import SwiftUI
    import Testing

    @testable import IBuddyUI

    #if canImport(AppKit)
        import AppKit
    #elseif canImport(UIKit)
        import UIKit
    #endif

    // Screens built from `List` and `Form` only lay out inside a real iOS scene, so these snapshots are iOS-only.
    // Record them on the pinned simulator: run the tests once, review the images, then run them again.

    /// Each screen in light and dark, at a phone's size.
    @Suite("Screen snapshots")
    @MainActor
    struct ScreenSnapshotTests {
        private let preferences: UserPreferences
        private let memory: UserMemory

        init() throws {
            let suite = "screens-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defaults.removePersistentDomain(forName: suite)
            preferences = UserPreferences(defaults: defaults)
            memory = UserMemory(defaults: defaults)
            memory.setName("Ana")
            memory.setHomeCity("Faro")
        }

        private func providers() async -> ProvidersSettingsModel {
            let model = ProvidersSettingsModel(
                statuses: {
                    [
                        ProviderStatus(
                            id: "apple", displayName: "Apple Intelligence", isOnDevice: true,
                            availability: .unavailable(.turnedOffByUser)),
                        ProviderStatus(
                            id: "mock", displayName: "Preview model", isOnDevice: true, availability: .available),
                    ]
                }, preferences: preferences)
            await model.refresh()
            return model
        }

        private func plugins() async -> PluginsSettingsModel {
            func manifest(_ id: String, _ name: String, requires: [ServiceKey] = []) -> PluginManifest {
                PluginManifest(
                    id: id, name: name, version: SemanticVersion(1, 0, 0), summary: "Does \(name.lowercased()) things.",
                    permissions: id == "reminders" ? [.reminders] : [], requires: requires)
            }
            let preferences = self.preferences
            preferences.setAlwaysAllowed(true, for: ToolID(pluginID: "reminders", toolName: "add_reminder"))
            let catalog = PluginCatalog(
                registrations: [
                    StubPlugin.registration(manifest("reminders", "Reminders")),
                    StubPlugin.registration(manifest("search", "Search", requires: ["test.index"])),
                    StubPlugin.registration(
                        PluginManifest(
                            id: "future", name: "Futuristic", version: SemanticVersion(1, 0, 0),
                            sdkVersion: SemanticVersion(9, 0, 0), summary: "Built for a later SDK.")),
                ], isEnabled: { preferences.isPluginEnabled($0) },
                makeContext: { manifest, _ in TestPluginContext(pluginID: manifest.id) })
            let model = PluginsSettingsModel(
                catalog: catalog, preferences: preferences,
                permissions: FakePermissions(statuses: [.reminders: .denied]))
            await model.refresh()
            return model
        }

        private func snapshot(_ screen: some View, named name: String, height: CGFloat = 640) {
            #if os(iOS)
                let suffix = "-ios"  // Keeps the iOS references beside the macOS ones.
            #else
                let suffix = ""
            #endif
            for (variant, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                let content = NavigationStack { screen }
                    .frame(width: 390, height: height)
                    .environment(\.colorScheme, scheme)
                #if canImport(AppKit)
                    let host = NSHostingView(rootView: content)
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    host.frame = CGRect(x: 0, y: 0, width: 390, height: height)
                    host.layoutSubtreeIfNeeded()
                    let view: NSView = host
                #else
                    let controller = UIHostingController(rootView: content)
                    controller.view.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
                    controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: height)
                    controller.view.layoutIfNeeded()
                    let view: UIView = controller.view
                #endif
                assertSnapshot(
                    of: view, as: .image(precision: 0.98, perceptualPrecision: 0.95),
                    named: "\(name)-\(variant)\(suffix)",
                    testName: "screen")
            }
        }

        @Test("Settings")
        func settings() async {
            let providers = await providers()
            let plugins = await plugins()
            snapshot(
                SettingsView(
                    providers: providers, plugins: plugins,
                    memory: MemorySettingsModel(memory: memory, preferences: preferences), openSystemSettings: {}),
                named: "settings", height: 320)
        }

        @Test("Providers")
        func providersScreen() async {
            snapshot(ProvidersSettingsView(model: await providers()), named: "providers")
        }

        @Test("Plugins")
        func pluginsScreen() async {
            snapshot(PluginsSettingsView(model: await plugins(), openSystemSettings: {}), named: "plugins", height: 420)
        }

        @Test("A plugin")
        func pluginDetail() async throws {
            let model = await plugins()
            let row = try #require(model.rows.first)
            snapshot(PluginDetailView(row: row, model: model, openSystemSettings: {}), named: "plugin-detail")
        }

        @Test("Preferences")
        func preferencesScreen() async {
            snapshot(PreferencesSettingsView(model: await providers()), named: "preferences", height: 360)
        }

        @Test("Memory")
        func memoryScreen() {
            snapshot(
                MemorySettingsView(model: MemorySettingsModel(memory: memory, preferences: preferences)),
                named: "memory")
        }

        @Test(.spec("confirmations/a-long-confirmation-at-the-largest-text-size"))
        func aLongConfirmationAtTheLargestTextSize() {
            let request = ConfirmationRequest(
                toolID: ToolID(pluginID: "ibuddy.calendar", toolName: "delete_event"),
                summary:
                    "Delete \u{201C}Quarterly planning with the whole team and the invited guests\u{201D}, a repeating event, "
                    + "every Monday, starting Monday, December 14 at 9:00 AM, in Work (Google), at Building 4, Floor 12? "
                    + "Only this one will go; the others stay.",
                allowsAlwaysAllow: false, reason: .untrustedContent, isDestructive: true)
            snapshot(
                ConfirmationSheetContent(request: request, onApprove: { _ in }, onDeny: {})
                    .dynamicTypeSize(.accessibility3),
                named: "confirmation-long-ax3")
        }
    }
#endif
