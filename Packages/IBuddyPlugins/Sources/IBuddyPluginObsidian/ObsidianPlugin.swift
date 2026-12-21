public import IBuddyPluginSDK

/// Lets the assistant search and read the user's Obsidian vault, and shows what it finds.
///
/// It owns the vault as a knowledge source: the platform indexes it and searches it, and the plugin supplies how a
/// vault is parsed, the two read tools, the three write tools (each confirmed, none ever "always allowed"), and
/// the cards.
public struct ObsidianPlugin: IBuddyPlugin {
    public static let manifest = PluginManifest(
        id: "ibuddy.obsidian", name: "Obsidian", version: SemanticVersion(1, 0, 0),
        summary:
            "Search and read your Obsidian notes, PDFs, Office files and images, and add to notes, change them and tick tasks, after you confirm.",
        category: .knowledge, permissions: [], dataPolicy: .unrestricted)

    private let context: any PluginContext
    private let registry: VaultRegistry

    /// Creates the plugin over the app's retrieval service and file access.
    public init(context: any PluginContext) {
        self.context = context
        self.registry = VaultRegistry(context: context)
    }

    public func tools() async -> [any AssistantTool] {
        [
            SearchNotesTool(registry: registry, knowledge: context.knowledge),
            ReadNoteTool(registry: registry, knowledge: context.knowledge),
            AddToNoteTool(registry: registry, knowledge: context.knowledge),
            EditNoteTool(registry: registry, knowledge: context.knowledge),
            SaveToVaultTool(registry: registry, knowledge: context.knowledge),
        ]
    }

    public func renderers() -> [any ResultRenderer] { [ObsidianRenderer(registry: registry)] }

    public func sourcePreviewers() -> [any SourcePreviewer] {
        [ObsidianPreviewer(pluginID: Self.manifest.id, registry: registry)]
    }

    public func sourceConnectors() -> [any SourceConnector] {
        [ObsidianConnector(pluginID: Self.manifest.id, context: context, registry: registry)]
    }
}
