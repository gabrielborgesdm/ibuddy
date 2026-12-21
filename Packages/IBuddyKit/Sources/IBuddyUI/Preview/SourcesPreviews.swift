#if DEBUG
    import Foundation
    import IBuddyPluginSDK
    import IBuddyServices
    import SwiftUI

    /// A connector that connects nothing, for previews.
    struct PreviewConnector: SourceConnector {
        let pluginID = "ibuddy.obsidian"
        let title = "Choose Vault Folder…"
        let hint = "Vaults are usually in iCloud Drive › Obsidian or On My iPhone › Obsidian"
        func connect(folder _: URL) async throws -> String { "vault-1" }
        func disconnect(sourceID _: String) async throws {}
        func reconnect(sourceID _: String, folder _: URL) async throws {}
    }

    /// A sources controller that shows the statuses it is given.
    struct PreviewSourcesController: SourcesControlling {
        var statuses: [SourceStatus]

        func statusUpdates() -> AsyncStream<[SourceStatus]> {
            AsyncStream { continuation in
                continuation.yield(statuses)
                continuation.finish()
            }
        }

        func connectors() -> [any SourceConnector] { [PreviewConnector()] }
        func modelDownloadSize() async -> Int64 { 273_000_000 }
        func startModelDownload(allowCellular _: Bool) async -> SearchModelAssets.Start { .started }
        func waitForWiFi() async {}
        func cancelModelDownload() async {}
        func setCloudAllowed(_: Bool, sourceID _: String) async throws {}
        func reindex(sourceID _: String) async {}
        func downloadMissingFiles(sourceID _: String) async {}
    }

    enum SourcesSamples {
        static let longName = String(repeating: "A long vault name ", count: 5).prefix(80).description

        static func vault(
            name: String = "Personal", phase: SourceStatus.Phase = .idle, done: Int = 0, total: Int = 0,
            model: SearchModelState = .ready, inCloud: Int = 0, unreadable: Int = 0, cloud: Bool = true
        ) -> SourceStatus {
            SourceStatus(
                id: "vault-1", name: name, ownerPluginID: "ibuddy.obsidian", phase: phase, filesDone: done,
                filesTotal: total, updatedAt: Date().addingTimeInterval(-300),
                counts: ["markdown": 163, "pdf": 25, "image": 150], inCloud: inCloud,
                unreadable: (0..<unreadable).map {
                    UnreadableFile(documentID: "Folder/File \($0).pdf", reason: "Couldn't be read")
                },
                cloudAllowed: cloud, model: model)
        }

        @MainActor
        static func screen(
            _ statuses: [SourceStatus], alert: SourcesModel.Alert? = nil, error: String? = nil,
            choices: [String] = []
        ) -> some View {
            let model = SourcesModel(controller: PreviewSourcesController(statuses: statuses), statuses: statuses)
            model.alert = alert
            model.connectionError = error
            model.errorPluginID = error == nil ? nil : "ibuddy.obsidian"
            model.choices = choices
            return NavigationStack { SourcesView(model: model) }
        }
    }

    #Preview("Sources: nothing connected") { SourcesSamples.screen([]) }
    #Preview("Sources: not a vault") { SourcesSamples.screen([], error: "This folder isn't an Obsidian vault") }
    #Preview("Sources: several vaults in the folder") {
        SourcesSamples.screen(
            [], error: "This folder holds several vaults. Choose one:", choices: ["Personal", "Work", "Recipes"])
    }
    #Preview("Sources: loading the model") { SourcesSamples.screen([SourcesSamples.vault(model: .loading)]) }
    #Preview("Sources: model ready") { SourcesSamples.screen([SourcesSamples.vault(model: .ready)]) }
    #Preview("Sources: download the model?") {
        SourcesSamples.screen([SourcesSamples.vault(model: .notDownloaded)], alert: .downloadModel(megabytes: 273))
    }
    #Preview("Sources: download over cellular?") {
        SourcesSamples.screen([SourcesSamples.vault(model: .notDownloaded)], alert: .useCellular(megabytes: 273))
    }
    #Preview("Sources: waiting for Wi-Fi") { SourcesSamples.screen([SourcesSamples.vault(model: .waitingForWiFi)]) }
    #Preview("Sources: downloading the model") {
        SourcesSamples.screen([
            SourcesSamples.vault(model: .downloading(receivedBytes: 120_000_000, totalBytes: 273_000_000))
        ])
    }
    #Preview("Sources: download failed") { SourcesSamples.screen([SourcesSamples.vault(model: .downloadFailed)]) }
    #Preview("Sources: no storage") { SourcesSamples.screen([SourcesSamples.vault(model: .noStorage)]) }
    #Preview("Sources: preparing the model") { SourcesSamples.screen([SourcesSamples.vault(model: .preparing)]) }
    #Preview("Sources: adding meaning") {
        SourcesSamples.screen([SourcesSamples.vault(phase: .addingMeaning, done: 40, total: 338)])
    }
    #Preview("Sources: indexing") {
        SourcesSamples.screen([SourcesSamples.vault(phase: .indexing, done: 40, total: 338, model: .notDownloaded)])
    }
    #Preview("Sources: paused") { SourcesSamples.screen([SourcesSamples.vault(phase: .paused, done: 40, total: 338)]) }
    #Preview("Sources: up to date, cloud off") { SourcesSamples.screen([SourcesSamples.vault(cloud: false)]) }
    #Preview("Sources: files in iCloud and unreadable files") {
        SourcesSamples.screen([SourcesSamples.vault(inCloud: 12, unreadable: 3)])
    }
    #Preview("Sources: words only") { SourcesSamples.screen([SourcesSamples.vault(model: .notDownloaded)]) }
    #Preview("Sources: can't run the model") { SourcesSamples.screen([SourcesSamples.vault(model: .cannotRun)]) }
    #Preview("Sources: can't open the vault") { SourcesSamples.screen([SourcesSamples.vault(phase: .needsAccess)]) }
    #Preview("Sources: index error") { SourcesSamples.screen([SourcesSamples.vault(phase: .failed)]) }
    #Preview("Sources: 80-character name, largest text, dark") {
        SourcesSamples.screen([
            SourcesSamples.vault(name: SourcesSamples.longName, phase: .indexing, done: 40, total: 338)
        ])
        .dynamicTypeSize(.accessibility5)
        .preferredColorScheme(.dark)
    }
#endif
