public import Foundation
public import IBuddyPluginSDK
internal import Synchronization
internal import UniformTypeIdentifiers

/// File access for one plugin, kept as security-scoped bookmarks the user's folder choices produce.
///
/// Bookmarks live under the plugin's id in `bookmarks`, so one plugin can't resolve another's: an instance only
/// ever reads keys that start with its own id. Reads go through `NSFileCoordinator`, and any path that leaves
/// the folder (`..`, an absolute path or a symlink out) is refused.
public struct BookmarkFileAccess: FileAccess {
    private let pluginID: String
    private let bookmarks: any PluginStorage
    private let textCache: ExtractedTextCache?

    /// Creates the file access of `pluginID`.
    ///
    /// - Parameters:
    ///   - pluginID: The plugin whose folders these are.
    ///   - bookmarks: Where bookmarks are kept. All plugins may share one store: keys carry the plugin id.
    ///   - textCacheDirectory: Where text read from PDFs and images is cached by file hash.
    public init(pluginID: String, bookmarks: any PluginStorage, textCacheDirectory: URL? = nil) {
        self.pluginID = pluginID
        self.bookmarks = bookmarks
        self.textCache = textCacheDirectory.map {
            ExtractedTextCache(directory: $0.appending(path: "p-" + Self.safe(pluginID)))
        }
    }

    private static func safe(_ id: String) -> String {
        String(id.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "_" })
    }

    private var indexKey: String { "files-index/\(pluginID)" }

    private func key(_ id: String) -> String { "files/\(pluginID)/\(id)" }

    public func grantFolder(_ folder: URL, id: String) async throws {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let data = try folder.bookmarkData(
            options: Self.creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
        try await bookmarks.set(data, forKey: key(id))
        var ids = await grantedFolderIDs()
        if !ids.contains(id) { ids.append(id) }
        try await bookmarks.set(try JSONEncoder().encode(ids), forKey: indexKey)
    }

    public func subfolders(of folder: URL, containing marker: String) async -> [String] {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let children =
            (try? manager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return children.filter { child in
            (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                && manager.fileExists(atPath: child.appending(path: marker).path)
        }
        .map { $0.lastPathComponent.precomposedStringWithCanonicalMapping }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func grantSubfolder(_ name: String, of folder: URL, id: String) async throws {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            throw FileAccessError.outsideFolder(name)
        }
        // The user granted the parent, so its access must be held while the child's bookmark is made.
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        try await grantFolder(folder.appending(path: name, directoryHint: .isDirectory), id: id)
    }

    public func grantedFolderIDs() async -> [String] {
        guard let data = try? await bookmarks.data(forKey: indexKey),
            let ids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return ids
    }

    public func folder(id: String) async throws -> any GrantedFolder {
        guard await grantedFolderIDs().contains(id), let data = try await bookmarks.data(forKey: key(id)) else {
            throw FileAccessError.notGranted(id)
        }
        var stale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: data, options: Self.resolutionOptions, relativeTo: nil,
                bookmarkDataIsStale: &stale)
        } catch {
            throw FileAccessError.accessLost(id)
        }
        let folder = try BookmarkedFolder(url: url, id: id, textCache: textCache)
        if stale, let fresh = try? url.bookmarkData(options: Self.creationOptions) {
            try? await bookmarks.set(fresh, forKey: key(id))
        }
        return folder
    }

    public func grantBackup(id: String) async -> Data? {
        guard await grantedFolderIDs().contains(id) else { return nil }
        return try? await bookmarks.data(forKey: key(id))
    }

    public func restoreGrant(_ backup: Data, id: String) async {
        try? await bookmarks.set(backup, forKey: key(id))
        var ids = await grantedFolderIDs()
        if !ids.contains(id) { ids.append(id) }
        try? await bookmarks.set(try? JSONEncoder().encode(ids), forKey: indexKey)
    }

    public func revokeFolder(id: String) async {
        try? await bookmarks.set(nil, forKey: key(id))
        let ids = await grantedFolderIDs().filter { $0 != id }
        try? await bookmarks.set(try? JSONEncoder().encode(ids), forKey: indexKey)
        // Text read from the folder's files is part of what IBuddy stored from it.
        textCache?.removeAll()
    }

    #if os(macOS)
        private static let creationOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
        private static let resolutionOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    #else
        private static let creationOptions: URL.BookmarkCreationOptions = []
        private static let resolutionOptions: URL.BookmarkResolutionOptions = []
    #endif
}

/// A folder opened from a bookmark.
///
/// Access to it lasts as long as this value does.
final class BookmarkedFolder: GrantedFolder, Sendable {
    let name: String
    private let root: URL
    /// The URL access was started on: it is the one to stop it on, not `root`, which is its canonical spelling.
    private let accessURL: URL
    private let id: String
    private let scoped: Bool
    private let textCache: ExtractedTextCache?
    /// NFC path to the path as the file system spells it, for files whose names aren't in NFC.
    private let realPaths = Mutex<[String: String]>([:])

    init(url: URL, id: String, textCache: ExtractedTextCache? = nil) throws {
        self.textCache = textCache
        accessURL = url
        scoped = url.startAccessingSecurityScopedResource()
        root = URL(fileURLWithPath: Self.canonicalPath(url.path), isDirectory: true)
        name = url.lastPathComponent.precomposedStringWithCanonicalMapping
        self.id = id
        guard FileManager.default.fileExists(atPath: root.path) else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            throw FileAccessError.accessLost(id)
        }
    }

    deinit {
        if scoped { accessURL.stopAccessingSecurityScopedResource() }
    }

    func entries() async throws -> [FileEntry] {
        let root = self.root
        // A folder that moved or was deleted is lost access, not an empty folder.
        guard FileManager.default.fileExists(atPath: root.path) else { throw FileAccessError.accessLost(id) }
        let scan = Task.detached { try Self.scan(root) }
        // A detached task doesn't inherit cancellation, so it is passed on.
        let found = try await withTaskCancellationHandler {
            try await scan.value
        } onCancel: {
            scan.cancel()
        }
        realPaths.withLock { map in
            map = Dictionary(found.map { ($0.nfc, $0.raw) }, uniquingKeysWith: { first, _ in first })
        }
        return found.map(\.entry)
    }

    func url(for path: String) throws -> URL {
        let raw = realPaths.withLock { $0[path.precomposedStringWithCanonicalMapping] } ?? path
        let parts = raw.split(separator: "/", omittingEmptySubsequences: true)
        guard !raw.hasPrefix("/"), !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else {
            throw FileAccessError.outsideFolder(path)
        }
        let candidate = parts.reduce(root) { $0.appending(path: String($1)) }
        let resolved = Self.canonicalPath(candidate.path)
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard resolved.hasPrefix(base) else { throw FileAccessError.outsideFolder(path) }
        return candidate
    }

    func read(_ path: String) async throws -> Data {
        let url = try url(for: path)
        return try await Task.detached { try Self.coordinatedRead(url, path: path) }.value
    }

    func exists(_ path: String) async -> Bool {
        guard let url = try? url(for: path) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func startDownloading(_ path: String) async {
        guard let url = try? url(for: path) else { return }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    /// The real path of `path`, with every symlink resolved.
    ///
    /// For a file that doesn't exist, the real path of its nearest folder that does, and the rest of the path after it.
    /// (`URL.resolvingSymlinksInPath` drops
    /// `/private`, so it can't be compared with the file system's own paths.)
    static func canonicalPath(_ path: String) -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(path, &buffer) != nil { return String(cString: buffer) }
        var rest: [String] = []
        var current = URL(fileURLWithPath: path)
        while current.path != "/" {
            rest.insert(current.lastPathComponent, at: 0)
            current = current.deletingLastPathComponent()
            if realpath(current.path, &buffer) != nil {
                return ([String(cString: buffer)] + rest).joined(separator: "/")
            }
        }
        return path
    }

    // MARK: Text

    func extractText(_ path: String) async throws -> ExtractedFileText {
        let data = try await read(path)
        let hash = ExtractedTextCache.hash(of: data)
        if let cached = textCache?.text(forHash: hash) { return cached }
        let ext = (path as NSString).pathExtension.lowercased()
        let result: ExtractedFileText
        if Self.imageExtensions.contains(ext) {
            let text = try await SharedOCR().recognize(imageData: data)
            result = ExtractedFileText(pages: [text], usedOCR: true)
        } else {
            guard let type = UTType(filenameExtension: ext) else { throw DocumentExtractionError.unsupported }
            let document = try await DocumentTextExtractor().extract(data, type: type, progress: nil)
            let pages = type.conforms(to: .pdf) ? Self.pages(of: document.text) : [document.text]
            result = ExtractedFileText(pages: pages, usedOCR: document.summary.usedOCR)
        }
        textCache?.store(result, forHash: hash)
        return result
    }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "bmp"]

    /// Splits the PDF reader's `--- Page N ---` markers into one text per page.
    static func pages(of text: String) -> [String] {
        var pages: [String] = []
        var current: [Substring] = []
        var started = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("--- Page "), line.hasSuffix(" ---") {
                if started {
                    pages.append(current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
                }
                current = []
                started = true
            } else {
                current.append(line)
            }
        }
        if started { pages.append(current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)) }
        return pages.isEmpty ? [text] : pages
    }

    // MARK: Writing

    func write(_ path: String, transform: @escaping @Sendable (Data?) throws -> Data?) async throws {
        let url = try url(for: path)
        try Self.refuseHidden(path)
        try Task.checkCancellation()
        // The coordinated block is synchronous and may block on iCloud, so it runs off the caller's executor.
        try await Task.detached { [root] in
            try Self.coordinatedWrite(url, path: path, root: root, transform: transform)
        }.value
    }

    /// A plugin may not write into a hidden folder or to a hidden file, whatever its own settings say.
    static func refuseHidden(_ path: String) throws {
        if path.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { throw FileAccessError.hidden(path) }
    }

    func create(_ path: String, data: Data) async throws {
        try await write(path) { current in
            if current != nil { throw FileAccessError.exists(path) }
            return data
        }
    }

    func uniqueName(in folder: String, base: String, extension fileExtension: String) async throws -> String {
        let parts = folder.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !folder.hasPrefix("/"), !parts.contains(".."), !parts.contains(".") else {
            throw FileAccessError.outsideFolder(folder)
        }
        let suffix = fileExtension.isEmpty ? "" : "." + fileExtension
        for number in 0...Self.uniqueNameLimit {
            let name = number == 0 ? base + suffix : "\(base)-\(number)" + suffix
            let path = (parts + [name]).joined(separator: "/")
            if !(await exists(path)) { return name }
        }
        throw FileAccessError.exists(base + suffix)
    }

    /// How many numbered names are tried before giving up.
    static let uniqueNameLimit = 1_000

    private static func coordinatedWrite(
        _ url: URL, path: String, root: URL, transform: @Sendable (Data?) throws -> Data?
    ) throws {
        var coordinationError: NSError?
        var outcome: Result<Void, any Error> = .success(())
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: [], error: &coordinationError
        ) { writable in
            do {
                // The path is resolved again inside the lock: what it names may have changed since it was checked.
                let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
                guard canonicalPath(writable.path).hasPrefix(base) else { throw FileAccessError.outsideFolder(path) }
                var current: Data?
                // An older iCloud placeholder (`.name.ext.icloud`) means the file exists but isn't downloaded: writing
                // here would make a second, empty file next to it.
                let placeholder = writable.deletingLastPathComponent()
                    .appending(path: "." + writable.lastPathComponent + ".icloud")
                if FileManager.default.fileExists(atPath: placeholder.path) { throw FileAccessError.inCloud(path) }
                if FileManager.default.fileExists(atPath: writable.path) {
                    let values = try? writable.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                    if let status = values?.ubiquitousItemDownloadingStatus, status != .current {
                        throw FileAccessError.inCloud(path)
                    }
                    current = try Data(contentsOf: writable)
                }
                guard let updated = try transform(current) else { return }
                try FileManager.default.createDirectory(
                    at: writable.deletingLastPathComponent(), withIntermediateDirectories: true)
                // The folders just made are checked too: a symlink can't have been made by this code, but the check
                // is cheap and keeps the rule in one place.
                guard canonicalPath(writable.path).hasPrefix(base) else { throw FileAccessError.outsideFolder(path) }
                try updated.write(to: writable, options: .atomic)
            } catch {
                outcome = .failure(error)
            }
        }
        if let coordinationError { throw coordinationError }
        try outcome.get()
    }

    // MARK: Reading

    private static func coordinatedRead(_ url: URL, path: String) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, any Error> = .failure(FileAccessError.missing(path))
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url, options: [.withoutChanges], error: &coordinationError
        ) { readable in
            do {
                let values = try? readable.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                if let status = values?.ubiquitousItemDownloadingStatus, status != .current {
                    result = .failure(FileAccessError.inCloud(path))
                    return
                }
                result = .success(try Data(contentsOf: readable))
            } catch CocoaError.fileReadNoSuchFile {
                result = .failure(FileAccessError.missing(path))
            } catch {
                result = .failure(error)
            }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }
}
