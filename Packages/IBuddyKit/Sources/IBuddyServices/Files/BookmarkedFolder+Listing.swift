internal import Foundation
internal import IBuddyPluginSDK

extension BookmarkedFolder {
    // MARK: Listing

    struct Found {
        let nfc: String
        let raw: String
        let entry: FileEntry
    }

    static func scan(_ root: URL) throws -> [Found] {
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey,
        ]
        guard
            let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants])
        else { return [] }
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var found: [Found] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }
            // A symlink that leaves the folder is not part of it.
            guard url.path.hasPrefix(base), canonicalPath(url.path).hasPrefix(base) else { continue }
            var raw = String(url.path.dropFirst(base.count))
            var inCloud = (values?.ubiquitousItemDownloadingStatus).map { $0 != .current } ?? false
            // An older placeholder: `.name.ext.icloud` stands for `name.ext`.
            var components = raw.split(separator: "/").map(String.init)
            if var last = components.last, last.hasPrefix("."), last.hasSuffix(".icloud") {
                last = String(last.dropFirst().dropLast(".icloud".count))
                components[components.count - 1] = last
                raw = components.joined(separator: "/")
                inCloud = true
            }
            let entry = FileEntry(
                path: raw.precomposedStringWithCanonicalMapping, size: values?.fileSize ?? 0,
                modified: values?.contentModificationDate ?? .distantPast, isInCloud: inCloud)
            found.append(Found(nfc: entry.path, raw: raw, entry: entry))
        }
        return found.sorted { $0.nfc < $1.nfc }
    }
}
