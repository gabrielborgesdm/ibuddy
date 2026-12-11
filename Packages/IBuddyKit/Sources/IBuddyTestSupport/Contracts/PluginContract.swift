internal import Foundation
internal import IBuddyCore
public import IBuddyPluginSDK
internal import Testing

/// The rules every plugin must follow, as one reusable check.
///
/// ```swift
/// @Test func remindersFollowsTheContract() async {
///     await PluginContract.verify(PluginRegistration(RemindersPlugin.self))
/// }
/// ```
public enum PluginContract {
    /// Checks the manifest, the tools, the renderers, the services and the settings of a plugin.
    public static func verify(
        _ registration: PluginRegistration,
        context: (any PluginContext)? = nil
    ) async {
        let manifest = registration.manifest
        do {
            try manifest.validate()
        } catch {
            Issue.record("The manifest of '\(manifest.id)' is invalid: \(error)")
        }
        #expect(
            SemanticVersion.sdk.accepts(pluginTargeting: manifest.sdkVersion),
            "'\(manifest.id)' targets SDK \(manifest.sdkVersion), but this app implements \(SemanticVersion.sdk)")

        let plugin = registration.make(context ?? TestPluginContext(pluginID: manifest.id))
        await verifyTools(of: plugin, manifest: manifest)
        verifyRenderers(of: plugin, manifest: manifest)
        verifyServices(of: plugin, manifest: manifest)
        verifySettings(of: plugin, manifest: manifest)
    }

    private static func verifyTools(of plugin: any IBuddyPlugin, manifest: PluginManifest) async {
        let tools = await plugin.tools()
        let names = tools.map(\.name)
        #expect(Set(names).count == names.count, "'\(manifest.id)' declares two tools with the same name")
        for tool in tools {
            #expect(isValidToolName(tool.name), "'\(tool.name)' must be lowercase letters, digits and underscores")
            #expect(!tool.description.isEmpty, "Tool '\(tool.name)' needs a description for the model")
            if case .object = tool.parameters {
            } else {
                Issue.record("The parameters of '\(tool.name)' must be an object schema")
            }
        }
    }

    private static func verifyRenderers(of plugin: any IBuddyPlugin, manifest: PluginManifest) {
        let kinds = plugin.renderers().flatMap { Array($0.kinds) }
        #expect(Set(kinds).count == kinds.count, "'\(manifest.id)' has two renderers for the same attachment kind")
        #expect(!kinds.contains(""), "A renderer kind can't be empty")
    }

    private static func verifyServices(of plugin: any IBuddyPlugin, manifest: PluginManifest) {
        for key in manifest.provides {
            #expect(
                plugin.service(for: key) != nil,
                "'\(manifest.id)' says it provides '\(key)' but returns no implementation")
        }
        #expect(
            plugin.service(for: ServiceKey("not-provided-by-anyone")) == nil,
            "'\(manifest.id)' returns an implementation for a service it doesn't provide")
    }

    private static func verifySettings(of plugin: any IBuddyPlugin, manifest: PluginManifest) {
        guard let settings = plugin.settings() else { return }
        let keys = settings.toggles.map(\.key)
        #expect(Set(keys).count == keys.count, "'\(manifest.id)' has two settings with the same key")
    }

    private static func isValidToolName(_ name: String) -> Bool {
        guard let first = name.first, first.isLowercase, first.isASCII else { return false }
        return name.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "_" }
    }
}
