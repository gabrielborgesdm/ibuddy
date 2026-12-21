internal import BackgroundAssets
internal import Foundation
internal import System

/// The calls to Background Assets, kept in one place.
///
/// The pack's files sit at the pack's root:
/// `manifest.json`, `vocab.tsv`, the `.mlpackage` and the rest.
enum AssetPackManagerAdapter {
    static func isAvailableLocally(_ id: String) -> Bool {
        AssetPackManager.shared.assetPackIsAvailableLocally(withID: id)
    }

    /// The folder that holds the pack's files.
    static func folder(_: String) throws -> URL {
        try AssetPackManager.shared.url(for: FilePath("manifest.json")).deletingLastPathComponent()
    }

    static func downloadSize(_ id: String) async -> Int64 {
        guard let manifest = try? await AssetPackManager.shared.manifest,
            let pack = manifest.assetPacks.first(where: { $0.id == id })
        else { return 0 }
        return Int64(pack.downloadSize)
    }

    static func download(_ id: String, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        let manager = AssetPackManager.shared
        let manifest = try await manager.manifest
        guard let pack = manifest.assetPacks.first(where: { $0.id == id }) else { throw SearchModelError.network }
        let total = Int64(pack.downloadSize)
        let updates = Task {
            for await update in manager.statusUpdates(forAssetPackWithID: id) {
                if case .downloading(_, let fraction) = update {
                    progress(Int64(Double(total) * fraction.fractionCompleted), total)
                }
            }
        }
        defer { updates.cancel() }
        try await manager.ensureLocalAvailability(of: pack)
        return try folder(id)
    }

    static func cancel(_: String) async {
        // The system resumes a managed download itself; stopping it is done by cancelling the awaiting task.
    }

    static func remove(_ id: String) async {
        try? await AssetPackManager.shared.remove(assetPackWithID: id)
    }
}
