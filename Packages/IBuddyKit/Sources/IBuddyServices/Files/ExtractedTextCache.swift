internal import CryptoKit
internal import Foundation
internal import IBuddyPluginSDK

/// Remembers the text read from a file by the SHA-256 of its bytes, so a PDF or an image is recognized once.
///
/// The first recognition of a real vault took minutes, so an unchanged file must never be read again.
struct ExtractedTextCache: Sendable {
    let directory: URL

    static func hash(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func text(forHash hash: String) -> ExtractedFileText? {
        guard let data = try? Data(contentsOf: directory.appending(path: hash + ".json")) else { return nil }
        return try? JSONDecoder().decode(ExtractedFileText.self, from: data)
    }

    func store(_ text: ExtractedFileText, forHash hash: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(text) else { return }
        try? data.write(to: directory.appending(path: hash + ".json"), options: .atomic)
    }

    /// Deletes the whole cache.
    func removeAll() { try? FileManager.default.removeItem(at: directory) }
}
