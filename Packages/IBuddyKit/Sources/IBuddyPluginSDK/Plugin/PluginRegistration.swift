/// A plugin type ready to be instantiated by the catalog.
public struct PluginRegistration: Sendable {
    /// The plugin's manifest.
    public let manifest: PluginManifest
    /// Creates the plugin with its context.
    public let make: @Sendable (any PluginContext) -> any IBuddyPlugin

    /// Registers a plugin type.
    public init<Plugin: IBuddyPlugin>(_: Plugin.Type) {
        self.manifest = Plugin.manifest
        self.make = { Plugin(context: $0) }
    }

    /// Registers a plugin built by a closure, with an explicit manifest.
    ///
    /// Use this when the manifest isn't known statically, for example in tests that need several plugins.
    public init(manifest: PluginManifest, make: @escaping @Sendable (any PluginContext) -> any IBuddyPlugin) {
        self.manifest = manifest
        self.make = make
    }
}
