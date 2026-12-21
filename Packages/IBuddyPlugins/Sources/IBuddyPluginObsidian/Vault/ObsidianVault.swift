internal import Foundation
public import IBuddyPluginSDK

/// Where a note shows a file, so the file can be found by what is around it.
struct EmbedContext: Equatable, Sendable {
    /// The note's path.
    var note: String
    /// The note's title.
    var title: String
    /// The headings above the embed.
    var headingPath: [String]
    /// The start of the text just before and after the embed.
    var nearby: String
}

/// Why a vault's file can't be used, other than what the file system says.
enum VaultError: Error, Equatable {
    /// The note isn't saved as UTF-8 text, so it is left alone.
    case notUTF8(String)
}

/// One connected vault: its folder, a list of its files, how to read a note in it, and how to change one (through
/// the granted folder, which keeps the write rules).
///
/// A listing is kept until the next scan, so a tool call doesn't walk the folder again.
actor ObsidianVault {
    /// The files of the vault at one moment.
    struct Listing: Sendable {
        /// The files by canonical path.
        var files: [String: FileEntry]
        var links: VaultLinks
    }

    nonisolated let sourceID: String
    /// The vault's name, which is its folder's name, as Obsidian names a vault.
    nonisolated let name: String
    private let files: any FileAccess
    private var cachedFolder: (any GrantedFolder)?
    private var cachedListing: Listing?
    private var cachedEmbeds: [String: [EmbedContext]]?
    private let cache: VaultCache?

    /// Creates the vault `sourceID`, whose folder `files` opens.
    ///
    /// The folder is opened when it is first needed, so a vault whose folder can't be opened any more is still a
    /// vault: reading it fails with ``FileAccessError/accessLost(_:)``.
    init(sourceID: String, name: String, files: any FileAccess, cache: VaultCache? = nil) {
        self.sourceID = sourceID
        self.name = name
        self.files = files
        self.cache = cache
    }

    private func folder() async throws -> any GrantedFolder {
        if let cachedFolder { return cachedFolder }
        let opened = try await files.folder(id: sourceID)
        cachedFolder = opened
        return opened
    }

    /// The folder every Obsidian vault has at its top.
    static let marker = ".obsidian"

    /// Whether the folder is an Obsidian vault: it has an `.obsidian` folder.
    ///
    /// - Throws: The file access error when the folder can't be opened, which isn't the same as not a vault.
    func isVault() async throws -> Bool {
        try await folder().exists(Self.marker)
    }

    // MARK: Files

    /// Walks the vault again.
    @discardableResult
    func scan() async throws -> Listing {
        let entries = try await currentEntries()
        var files: [String: FileEntry] = [:]
        for entry in entries {
            let path = VaultFiles.canonical(entry.path)
            guard !VaultFiles.isHidden(path) else { continue }
            files[path] = entry
        }
        let listing = Listing(files: files, links: VaultLinks(paths: Array(files.keys)))
        cachedListing = listing
        cachedEmbeds = nil
        await refreshCache(listing)
        return listing
    }

    /// The folder's files.
    ///
    /// The open folder is reused; the bookmark is resolved again only when it can't be read, so a folder that moved or
    /// went away is noticed.
    private func currentEntries() async throws -> [FileEntry] {
        if let open = cachedFolder {
            do {
                return try await open.entries()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                cachedFolder = nil
            }
        }
        return try await folder().entries()
    }

    private func refreshCache(_ listing: Listing) async {
        guard let cache else { return }
        let settings = await settings()
        cache.update(
            VaultCache.Entry(
                sourceID: sourceID, name: name, links: listing.links, settings: settings,
                hasDailyTemplate: settings.dailyNotesTemplatePath.flatMap { listing.links.path(matching: $0) } != nil))
    }

    /// The files as of the last scan, scanning if there was none.
    func listing() async throws -> Listing {
        if let cachedListing { return cachedListing }
        return try await scan()
    }

    /// The bytes of the file at `path`, a canonical path from a listing.
    func data(of path: String) async throws -> Data {
        let listing = try await listing()
        guard let entry = listing.files[path] else { throw FileAccessError.missing(path) }
        return try await folder().read(entry.path)
    }

    /// The text read from a PDF, an Office file or an image.
    func extractedText(of path: String) async throws -> ExtractedFileText {
        let listing = try await listing()
        guard let entry = listing.files[path] else { throw FileAccessError.missing(path) }
        return try await folder().extractText(entry.path)
    }

    /// The file's own address, for opening it in the Files app.
    func fileURL(of path: String) async -> URL? {
        guard let entry = try? await listing().files[path] else { return nil }
        return try? await folder().url(for: entry.path)
    }

    func startDownloading(_ path: String) async {
        guard let entry = try? await listing().files[path] else { return }
        await (try? await folder())?.startDownloading(entry.path)
    }

    /// Reads and parses the note at `path`.
    func note(at path: String) async throws -> (entry: FileEntry, note: ParsedNote) {
        let listing = try await listing()
        guard let entry = listing.files[path] else { throw FileAccessError.missing(path) }
        if entry.isInCloud { throw FileAccessError.inCloud(path) }
        let data = try await folder().read(entry.path)
        guard let text = String(data: data, encoding: .utf8) else { throw VaultError.notUTF8(path) }
        return (entry, NoteParser.parse(text))
    }

    // MARK: Writing

    /// Changes one file inside the vault, in one coordinated write.
    ///
    /// See ``GrantedFolder/write(_:transform:)``.
    func write(_ path: String, transform: @escaping @Sendable (Data?) throws -> Data?) async throws {
        try await folder().write(path, transform: transform)
    }

    /// Creates a file that isn't there yet.
    func create(_ path: String, data: Data) async throws {
        try await folder().create(path, data: data)
    }

    /// A file name for `base` that nothing in `folder` has.
    func uniqueName(in folder: String, base: String, extension fileExtension: String) async throws -> String {
        try await self.folder().uniqueName(in: folder, base: base, extension: fileExtension)
    }

    /// The bytes of a file as of now, or `nil` when it isn't there.
    func currentData(at path: String) async -> Data? {
        try? await folder().read(path)
    }

    /// Forgets what the vault last looked like, so the next call scans it again.
    func forgetListing() { cachedListing = nil }

    // MARK: Settings

    /// The vault's own settings, or Obsidian's defaults for any file that isn't there.
    func settings() async -> VaultSettings {
        let opened = try? await folder()
        let app = try? await opened?.read(".obsidian/app.json")
        let daily = try? await opened?.read(".obsidian/daily-notes.json")
        return VaultSettings(app: app, dailyNotes: daily)
    }

    // MARK: Embeds

    /// Where each file that isn't a note is shown in a note, by the file's canonical path.
    func embedContexts() async -> [String: [EmbedContext]] {
        if let cachedEmbeds { return cachedEmbeds }
        guard let listing = try? await listing() else { return [:] }
        var result: [String: [EmbedContext]] = [:]
        for path in listing.files.keys.sorted() where VaultFiles.isNote(path) && listing.files[path]?.isInCloud == false
        {
            guard let (_, parsed) = try? await note(at: path) else { continue }
            let title = Self.title(of: path)
            for reference in parsed.references where reference.kind != .image {
                guard let target = listing.links.resolve(reference.target, from: path), target != path,
                    !VaultFiles.isNote(target)
                else { continue }
                let context = EmbedContext(
                    note: path, title: title, headingPath: reference.headingPath,
                    nearby: Self.nearby(reference.blockIndex, in: parsed))
                if !(result[target]?.contains(context) ?? false) { result[target, default: []].append(context) }
            }
        }
        cachedEmbeds = result
        return result
    }

    /// The start of the blocks before and after block `index`, that aren't themselves embeds.
    private static func nearby(_ index: Int, in note: ParsedNote) -> String {
        var parts: [String] = []
        for neighbour in [index - 1, index + 1] where note.blocks.indices.contains(neighbour) {
            let block = note.blocks[neighbour]
            guard !block.text.contains("[image: "), !block.text.contains("[pdf: ") else { continue }
            parts.append(String(block.text.prefix(200)).replacingOccurrences(of: "\n", with: " "))
        }
        return parts.joined(separator: " ")
    }

    /// A note's title: its file name without the extension.
    static func title(of path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
