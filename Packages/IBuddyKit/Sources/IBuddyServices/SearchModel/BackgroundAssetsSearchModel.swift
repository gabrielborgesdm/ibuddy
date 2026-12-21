public import Foundation

/// The model as an Apple-hosted Background Assets pack, for Release builds.
public struct BackgroundAssetsSearchModel: SearchModelBackend {
    private let packID: String

    /// Creates the backend for the pack with this identifier.
    public init(packID: String) { self.packID = packID }

    public func localFolder() async -> URL? {
        guard AssetPackManagerAdapter.isAvailableLocally(packID) else { return nil }
        return try? AssetPackManagerAdapter.folder(packID)
    }

    public func downloadSize() async -> Int64 { await AssetPackManagerAdapter.downloadSize(packID) }

    public func download(progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        try await AssetPackManagerAdapter.download(packID, progress: progress)
    }

    public func cancelDownload() async { await AssetPackManagerAdapter.cancel(packID) }

    public func removeLocalCopy() async { await AssetPackManagerAdapter.remove(packID) }
}
