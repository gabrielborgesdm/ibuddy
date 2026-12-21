internal import Foundation
public import IBuddyPluginSDK
public import IBuddyServices

/// What the Sources screen asks of the app: the sources' status, and what the user can do to them.
///
/// The app answers it with the retrieval engine, the search model's downloads and the plugins' connectors. A
/// preview answers it with made-up values.
public protocol SourcesControlling: Sendable {
    /// The sources' status, now and every time it changes.
    func statusUpdates() -> AsyncStream<[SourceStatus]>
    /// How each plugin that has sources connects them.
    func connectors() -> [any SourceConnector]
    /// How many bytes the search model is, for the questions that ask before downloading.
    func modelDownloadSize() async -> Int64
    /// Starts downloading the search model.
    func startModelDownload(allowCellular: Bool) async -> SearchModelAssets.Start
    /// Holds a download that needs Wi-Fi until there is some.
    func waitForWiFi() async
    func cancelModelDownload() async
    /// Switches whether a cloud model may read the source.
    func setCloudAllowed(_ allowed: Bool, sourceID: String) async throws
    /// Reads every file of the source again.
    func reindex(sourceID: String) async
    /// The search model's state now, or `nil` when this build has no search model.
    func modelState() async -> SearchModelState?
    /// Asks iCloud to download the files that aren't on the device.
    func downloadMissingFiles(sourceID: String) async
}

extension SourcesControlling {
    /// No search model.
    public func modelState() async -> SearchModelState? { nil }
}
