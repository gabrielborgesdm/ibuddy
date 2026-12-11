internal import CryptoKit
public import Foundation
public import IBuddyPluginSDK

/// Plugin storage in the app group container, each plugin in its own folder.
///
/// Keys are hashed into file names, so any key text is safe and one plugin can't reach another's folder.
public struct AppGroupPluginStorage: PluginStorage {
    private let folder: URL

    /// Creates storage for one plugin under `directory`.
    public init(directory: URL, pluginID: String) {
        let safeID = pluginID.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "_" }
        self.folder = directory.appending(path: "plugins").appending(path: "p-" + String(safeID))
    }

    public func data(forKey key: String) async throws -> Data? {
        let file = fileURL(for: key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try Data(contentsOf: file)
    }

    public func set(_ data: Data?, forKey key: String) async throws {
        let file = fileURL(for: key)
        guard let data else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    private func fileURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        return folder.appending(path: digest.map { String(format: "%02x", $0) }.joined())
    }
}
