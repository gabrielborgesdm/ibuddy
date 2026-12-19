import IBuddyCore
import SwiftUI
import Testing

@testable import IBuddyPluginSDK
@testable import IBuddyTestSupport

private struct StubRenderer: ResultRenderer {
    let kinds: Set<String>
    @MainActor func card(for _: IBuddyPluginSDK.Attachment) -> AnyView { AnyView(EmptyView()) }
}

private struct StubService: PluginService {
    static let serviceKey: ServiceKey = "stub"
}

/// A plugin whose parts can be swapped to make it break one rule at a time.
///
/// SAFETY: the statics are only touched by the `.serialized` suite below, one test at a time.
private struct ConfigurablePlugin: IBuddyPlugin {
    // SAFETY: only mutated by the serialized suite.
    nonisolated(unsafe) static var manifestToUse = goodManifest
    nonisolated(unsafe) static var toolsToUse: [FakeTool] = [FakeTool(name: "good_tool")]
    nonisolated(unsafe) static var renderersToUse: [StubRenderer] = []
    nonisolated(unsafe) static var settingsToUse: PluginSettings?
    nonisolated(unsafe) static var providesImplementation = true

    static let goodManifest = PluginManifest(
        id: "test.good", name: "Good", version: SemanticVersion(1, 0, 0), summary: "A good plugin")
    static var manifest: PluginManifest { manifestToUse }

    init(context _: any PluginContext) {}

    func tools() async -> [any AssistantTool] { Self.toolsToUse }
    func renderers() -> [any ResultRenderer] { Self.renderersToUse }
    func settings() -> PluginSettings? { Self.settingsToUse }
    func service(for key: ServiceKey) -> (any PluginService)? {
        Self.providesImplementation && key == StubService.serviceKey ? StubService() : nil
    }

    static func reset() {
        manifestToUse = goodManifest
        toolsToUse = [FakeTool(name: "good_tool")]
        renderersToUse = []
        settingsToUse = nil
        providesImplementation = true
    }
}

@Suite("PluginContract checks itself", .serialized)
struct PluginContractTests {
    private func verify() async {
        await PluginContract.verify(PluginRegistration(ConfigurablePlugin.self))
    }

    private func expectViolation(_ configure: () -> Void) async {
        ConfigurablePlugin.reset()
        configure()
        await withKnownIssue { await verify() }
        ConfigurablePlugin.reset()
    }

    @Test("a correct plugin passes")
    func correctPluginPasses() async {
        ConfigurablePlugin.reset()
        ConfigurablePlugin.renderersToUse = [StubRenderer(kinds: ["stub.card"])]
        ConfigurablePlugin.settingsToUse = PluginSettings(
            title: "Stub", toggles: [PluginToggle(key: "a", title: "A", defaultValue: true)])
        await verify()
        ConfigurablePlugin.reset()
    }

    @Test("an invalid manifest fails")
    func invalidManifest() async {
        await expectViolation {
            ConfigurablePlugin.manifestToUse = PluginManifest(
                id: "Bad Id", name: "Bad", version: SemanticVersion(1, 0, 0), summary: "x")
        }
    }

    @Test("a plugin that targets another SDK version fails")
    func wrongSDK() async {
        await expectViolation {
            ConfigurablePlugin.manifestToUse = PluginManifest(
                id: "test.good", name: "Good", version: SemanticVersion(1, 0, 0),
                sdkVersion: SemanticVersion(SemanticVersion.sdk.major, SemanticVersion.sdk.minor + 1, 0), summary: "x")
        }
    }

    @Test("duplicate tool names fail")
    func duplicateTools() async {
        await expectViolation {
            ConfigurablePlugin.toolsToUse = [FakeTool(name: "same"), FakeTool(name: "same")]
        }
    }

    @Test("a badly named tool fails")
    func badToolName() async {
        await expectViolation { ConfigurablePlugin.toolsToUse = [FakeTool(name: "BadName")] }
    }

    @Test("a tool without a description fails")
    func missingDescription() async {
        await expectViolation { ConfigurablePlugin.toolsToUse = [FakeTool(name: "ok", description: "")] }
    }

    @Test("a tool whose parameters aren't an object schema fails")
    func nonObjectParameters() async {
        await expectViolation { ConfigurablePlugin.toolsToUse = [FakeTool(name: "ok", parameters: .string())] }
    }

    @Test("two renderers for the same kind fail")
    func duplicateRenderers() async {
        await expectViolation {
            ConfigurablePlugin.renderersToUse = [StubRenderer(kinds: ["a"]), StubRenderer(kinds: ["a"])]
        }
    }

    @Test("a provided service without an implementation fails")
    func missingServiceImplementation() async {
        await expectViolation {
            ConfigurablePlugin.manifestToUse = PluginManifest(
                id: "test.good", name: "Good", version: SemanticVersion(1, 0, 0), summary: "x", provides: ["stub"])
            ConfigurablePlugin.providesImplementation = false
        }
    }

    @Test("two settings with the same key fail")
    func duplicateSettings() async {
        await expectViolation {
            ConfigurablePlugin.settingsToUse = PluginSettings(
                title: "S",
                toggles: [
                    PluginToggle(key: "k", title: "A", defaultValue: true),
                    PluginToggle(key: "k", title: "B", defaultValue: false),
                ])
        }
    }
}
