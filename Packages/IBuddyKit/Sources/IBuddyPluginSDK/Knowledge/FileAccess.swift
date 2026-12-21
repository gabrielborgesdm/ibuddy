public import Foundation
public import IBuddyCore

/// What a folder the user chose holds.
public struct FileEntry: Sendable, Hashable {
    /// The path relative to the folder, with `/` separators, normalized to NFC.
    public var path: String
    /// The size in bytes.
    public var size: Int
    /// When it was last modified.
    public var modified: Date
    /// Whether it is still in iCloud and must be downloaded before it can be read.
    public var isInCloud: Bool

    /// Creates an entry.
    public init(path: String, size: Int, modified: Date, isInCloud: Bool = false) {
        self.path = path
        self.size = size
        self.modified = modified
        self.isInCloud = isInCloud
    }
}

/// Why a file couldn't be opened.
public enum FileAccessError: Error, Sendable, Hashable {
    /// The plugin has no grant under this id.
    case notGranted(String)
    /// The path leaves the folder the user chose.
    case outsideFolder(String)
    /// The grant's bookmark can no longer be resolved. The user must choose the folder again.
    case accessLost(String)
    /// The file is in iCloud and isn't downloaded yet.
    case inCloud(String)
    /// The file doesn't exist.
    case missing(String)
    /// A file is already there, and was not to be replaced.
    case exists(String)
    /// The path is in a hidden folder or names a hidden file, such as `.obsidian`. A plugin never writes there.
    case hidden(String)
}

extension FileAccessError: UserFacingError {
    public var userMessageKey: String {
        switch self {
        case .notGranted, .accessLost: "error.file.noAccess"
        case .outsideFolder: "error.file.outside"
        case .inCloud: "error.file.inCloud"
        case .missing: "error.file.missing"
        case .exists: "error.file.exists"
        case .hidden: "error.file.hidden"
        }
    }
}

/// The text read from a PDF, an Office file or an image.
public struct ExtractedFileText: Sendable, Hashable, Codable {
    /// One entry per page for a PDF; a single entry for anything else.
    public var pages: [String]
    /// Whether text recognition was used (a scanned page or an image).
    public var usedOCR: Bool

    /// Creates the value.
    public init(pages: [String], usedOCR: Bool) {
        self.pages = pages
        self.usedOCR = usedOCR
    }
}

/// A folder the user chose for a plugin.
public protocol GrantedFolder: Sendable {
    /// The folder's name.
    var name: String { get }
    /// Every file under it, without the contents. Dot-folders aren't skipped here: the plugin decides.
    func entries() async throws -> [FileEntry]
    /// The URL of `path` inside the folder.
    ///
    /// - Throws: ``FileAccessError/outsideFolder(_:)`` when `path` leaves the folder through `..` or a symlink.
    func url(for path: String) throws -> URL
    /// Reads a file through a file coordinator.
    func read(_ path: String) async throws -> Data
    /// Whether a file exists.
    func exists(_ path: String) async -> Bool
    /// Asks iCloud to download a file.
    func startDownloading(_ path: String) async
    /// Reads the text of a PDF, an Office file or an image on the device, with text recognition where needed.
    ///
    /// The result is cached by the file's hash, so a file that hasn't changed is never recognized twice.
    func extractText(_ path: String) async throws -> ExtractedFileText

    /// Changes one file through a file coordinator: reads its current contents, lets `transform` make the new
    /// ones, and writes them, all inside one coordinated write, so nothing else changes the file in between.
    ///
    /// `transform` gets the file's current bytes, or `nil` when the file doesn't exist yet, and returns the new
    /// bytes. Returning `nil` leaves the file as it is. Throwing from it writes nothing and rethrows. Folders
    /// the path needs are created. The path follows the same rules as for reading, and the file itself may not
    /// be a symlink that leaves the folder.
    ///
    /// - Throws: ``FileAccessError/outsideFolder(_:)`` when `path` leaves the folder through `..` or a symlink,
    ///   ``FileAccessError/hidden(_:)`` when it is in a hidden folder or a hidden file (the rule is enforced here, so
    ///   a plugin's settings can't point a write into one), ``FileAccessError/inCloud(_:)`` when the file isn't
    ///   downloaded yet, or an older iCloud placeholder (`.name.ext.icloud`) stands next to it.
    func write(_ path: String, transform: @escaping @Sendable (Data?) throws -> Data?) async throws
    /// Creates a file that doesn't exist yet, and its folders.
    ///
    /// - Throws: ``FileAccessError/exists(_:)`` when the file is already there, and the errors of
    ///   ``write(_:transform:)``.
    func create(_ path: String, data: Data) async throws
    /// A file name for `base` with `extension` that no file in `folder` (a path in this folder, `""` for the top)
    /// has: `base.ext`, then `base-1.ext`, `base-2.ext`.
    func uniqueName(in folder: String, base: String, extension: String) async throws -> String
}

/// Opens the folders and files the user chose for one plugin, using security-scoped bookmarks.
///
/// Each plugin gets its own, limited to its own grants.
public protocol FileAccess: Sendable {
    /// Keeps access to `folder`, which the user just chose, under `id`. Replaces an earlier grant with that id.
    func grantFolder(_ folder: URL, id: String) async throws
    /// The ids of the folders granted to the plugin.
    func grantedFolderIDs() async -> [String]
    /// Opens a granted folder.
    func folder(id: String) async throws -> any GrantedFolder
    /// Forgets a grant.
    func revokeFolder(id: String) async
    /// The names of the folders directly inside `folder`, which the user just chose, that contain `marker`,
    /// sorted. Hidden folders are skipped.
    ///
    /// A plugin uses it when the user picks the folder that holds what it wants, rather than the thing itself.
    func subfolders(of folder: URL, containing marker: String) async -> [String]
    /// Keeps access to the folder `name` directly inside `folder`, which the user just chose, under `id`.
    ///
    /// - Throws: ``FileAccessError/outsideFolder(_:)`` when `name` isn't a single folder name.
    func grantSubfolder(_ name: String, of folder: URL, id: String) async throws
    /// A copy of the grant `id`, to put back with ``restoreGrant(_:id:)`` when replacing it fails. `nil` when
    /// there is no grant under `id`.
    ///
    /// The copy is opaque: it is only good for ``restoreGrant(_:id:)`` on the same plugin's access.
    func grantBackup(id: String) async -> Data?
    /// Puts back a grant copied with ``grantBackup(id:)``, replacing whatever is under `id` now.
    func restoreGrant(_ backup: Data, id: String) async
}

extension FileAccess {
    /// None: file access that can't copy a grant can't put one back.
    public func grantBackup(id _: String) async -> Data? { nil }
    /// Nothing to put back.
    public func restoreGrant(_: Data, id _: String) async {}

    /// None: file access that can't look inside folders finds nothing.
    public func subfolders(of _: URL, containing _: String) async -> [String] { [] }
    /// Fails: file access that can't look inside folders can't grant one.
    public func grantSubfolder(_ name: String, of _: URL, id _: String) async throws {
        throw FileAccessError.outsideFolder(name)
    }
}

/// File access for a context that has none.
///
/// Every call fails.
public struct UnavailableFileAccess: FileAccess {
    /// Creates the value.
    public init() {}
    public func grantFolder(_: URL, id: String) async throws { throw FileAccessError.notGranted(id) }
    public func grantedFolderIDs() async -> [String] { [] }
    public func folder(id: String) async throws -> any GrantedFolder { throw FileAccessError.notGranted(id) }
    public func revokeFolder(id _: String) async {}
}
