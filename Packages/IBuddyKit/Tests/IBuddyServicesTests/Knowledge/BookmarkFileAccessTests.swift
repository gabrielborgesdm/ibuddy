import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("Bookmark file access")
struct BookmarkFileAccessTests {
    private let storage = InMemoryStorage()

    private func makeFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "fa-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "sub"), withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: root.appending(path: "sub/a.md"))
        try Data("secret".utf8).write(
            to: root.deletingLastPathComponent().appending(path: "outside-\(root.lastPathComponent).txt"))
        return root
    }

    @Test("a plugin reads a file inside the folder it was granted")
    func readsInside() async throws {
        let root = try makeFolder()
        let access = BookmarkFileAccess(pluginID: "a", bookmarks: storage)
        try await access.grantFolder(root, id: "vault")
        let folder = try await access.folder(id: "vault")
        #expect(try await folder.read("sub/a.md") == Data("inside".utf8))
        #expect(try await folder.entries().map(\.path) == ["sub/a.md"])
    }

    @Test(
        "one plugin can't resolve another plugin's bookmark",
        .spec("plugin-sdk/file-access-is-limited-to-the-plugin-s-own-folders"))
    func otherPluginRefused() async throws {
        let root = try makeFolder()
        try await BookmarkFileAccess(pluginID: "a", bookmarks: storage).grantFolder(root, id: "vault")
        let other = BookmarkFileAccess(pluginID: "b", bookmarks: storage)
        await #expect(throws: FileAccessError.notGranted("vault")) { _ = try await other.folder(id: "vault") }
        #expect(await other.grantedFolderIDs().isEmpty)
    }

    @Test("a path outside the chosen folder is refused")
    func outsideRefused() async throws {
        let root = try makeFolder()
        let access = BookmarkFileAccess(pluginID: "a", bookmarks: storage)
        try await access.grantFolder(root, id: "vault")
        let folder = try await access.folder(id: "vault")
        let outside = "outside-\(root.lastPathComponent).txt"
        for path in ["../\(outside)", "sub/../../\(outside)", "/etc/hosts"] {
            #expect(throws: FileAccessError.self) { _ = try folder.url(for: path) }
        }
        // A symlink that points out of the folder is refused too.
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "link.txt"),
            withDestinationURL: root.deletingLastPathComponent().appending(path: outside))
        #expect(throws: FileAccessError.self) { _ = try folder.url(for: "link.txt") }
        await #expect(throws: FileAccessError.self) { _ = try await folder.read("link.txt") }
        #expect(try await folder.entries().map(\.path) == ["sub/a.md"], "a symlink out of the folder isn't listed")
    }

    @Test("revoking forgets the grant")
    func revoke() async throws {
        let root = try makeFolder()
        let access = BookmarkFileAccess(pluginID: "a", bookmarks: storage)
        try await access.grantFolder(root, id: "vault")
        await access.revokeFolder(id: "vault")
        await #expect(throws: FileAccessError.notGranted("vault")) { _ = try await access.folder(id: "vault") }
    }

    @Test("text read from a file is cached by its hash")
    func extractedTextIsCached() async throws {
        let root = try makeFolder()
        let cache = FileManager.default.temporaryDirectory.appending(path: "cache-\(UUID().uuidString)")
        let access = BookmarkFileAccess(pluginID: "a", bookmarks: storage, textCacheDirectory: cache)
        try await access.grantFolder(root, id: "vault")
        let folder = try await access.folder(id: "vault")
        try Data("Hello text".utf8).write(to: root.appending(path: "note.txt"))
        let first = try await folder.extractText("note.txt")
        #expect(first.pages == ["Hello text"] && !first.usedOCR)
        // Changing the file in place makes a new hash, so the cache never serves stale text.
        try Data("Changed".utf8).write(to: root.appending(path: "note.txt"))
        #expect(try await folder.extractText("note.txt").pages == ["Changed"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.appending(path: "p-a").path).count == 2)
        await access.revokeFolder(id: "vault")
        #expect(!FileManager.default.fileExists(atPath: cache.appending(path: "p-a").path))
    }
}
