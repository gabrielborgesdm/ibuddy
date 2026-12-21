import Foundation
import IBuddyPluginSDK
import IBuddyServices
import IBuddyUI

// The sources of knowledge: registering them, keeping their index up to date, and what the screens use.

extension AppEnvironment {
    /// Registers the background task that keeps the index up to date.
    ///
    /// Call once, before the app finishes launching.
    func registerBackgroundWork() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        knowledge.scheduler.registerBackgroundTask(bundleID: bundleID)
    }

    /// Registers the sources connected before, then brings the index up to date and loads the search model.
    ///
    /// It starts with the app, not with a screen, so a vault is registered before any answer can read it. A source
    /// that couldn't be registered (before the first unlock after a restart) is tried again when protected data
    /// becomes available and when the app becomes active.
    func startKnowledge() {
        let connectors = catalog.sourceConnectors()
        knowledge.lifecycle.start(
            restore: { await Self.restore(connectors) }, scheduler: knowledge.scheduler)
    }

    private static func restore(_ connectors: [any SourceConnector]) async -> Bool {
        var restored = true
        for connector in connectors where !(await connector.restore()) { restored = false }
        return restored
    }

    /// The app became active: sources that weren't registered yet are tried again, and changed files are read again.
    func knowledgeBecameActive() async {
        let connectors = catalog.sourceConnectors()
        await knowledge.lifecycle.retryRestore { await Self.restore(connectors) }
        await knowledge.scheduler.becameActive()
    }

    /// The app went to the background: a first index that didn't finish continues in a processing task.
    func knowledgeEnteredBackground() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        knowledge.scheduler.scheduleBackgroundTask(bundleID: bundleID)
    }

    /// What Settings › Sources uses.
    func makeSourcesController() -> LiveSourcesController {
        LiveSourcesController(stack: knowledge, catalog: catalog)
    }

    /// What opens the notes and files an answer cites.
    func makeNotePreviewer() -> CatalogNotePreviewer { CatalogNotePreviewer(catalog: catalog) }
}
