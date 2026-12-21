internal import Foundation
internal import IBuddyAgent
internal import IBuddyPluginSDK
internal import IBuddyServices

/// The retrieval engine a scenario runs over: words only, with the fixture vault connected to the Obsidian plugin.
///
/// Each scenario gets its own engine and its own copy of the vault in a temporary folder, so nothing is shared
/// between scenarios and a scenario that writes to its notes never changes the fixture.
struct KnowledgeWorld: Sendable {
    let engine: KnowledgeEngine
    /// The fixture vault, which is only ever read.
    let vault: URL
    private let directory: URL
    private let bookmarks = MemoryStorage()

    init(vault: URL, embedding: any SearchEmbedding = NoSearchModel()) {
        self.vault = vault
        directory = FileManager.default.temporaryDirectory.appending(path: "ibuddy-evals-\(UUID().uuidString)")
        engine = KnowledgeEngine(directory: directory.appending(path: "engine"), embedding: embedding)
    }

    /// A temporary folder of this world, for the search model's compiled copy.
    var scratch: URL { directory }

    func files(for pluginID: String) -> any FileAccess {
        BookmarkFileAccess(
            pluginID: pluginID, bookmarks: bookmarks, textCacheDirectory: directory.appending(path: "text-cache"))
    }

    /// Connects a copy of the vault to every plugin that connects sources, and waits for the first index.
    func connect(_ catalog: PluginCatalog) async {
        guard FileManager.default.fileExists(atPath: vault.path(percentEncoded: false)) else { return }
        let copy = directory.appending(path: "vaults", directoryHint: .isDirectory)
            .appending(path: vault.lastPathComponent, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(
                at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: vault, to: copy)
        } catch {
            return
        }
        for connector in catalog.sourceConnectors() { _ = try? await connector.connect(folder: copy) }
        await engine.waitForIdle()
    }
}
