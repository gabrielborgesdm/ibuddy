import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("Bookmark file access: writes")
struct BookmarkFileWriteTests {
    private let storage = InMemoryStorage()

    private struct Setup {
        let root: URL
        let outside: URL
        let folder: any GrantedFolder
    }

    private func makeSetup() async throws -> Setup {
        let parent = FileManager.default.temporaryDirectory.appending(path: "fw-\(UUID().uuidString)")
        let root = parent.appending(path: "vault")
        let outside = parent.appending(path: "elsewhere")
        try FileManager.default.createDirectory(at: root.appending(path: "Notes"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: root.appending(path: "Notes/a.md"))
        try Data("secret".utf8).write(to: outside.appending(path: "other.md"))
        let access = BookmarkFileAccess(pluginID: "a", bookmarks: storage)
        try await access.grantFolder(root, id: "vault")
        return Setup(root: root, outside: outside, folder: try await access.folder(id: "vault"))
    }

    @Test("write changes a file from what it holds, inside one coordinated write")
    func writeTransforms() async throws {
        let setup = try await makeSetup()
        try await setup.folder.write("Notes/a.md") { current in (current ?? Data()) + Data(" more".utf8) }
        #expect(try await setup.folder.read("Notes/a.md") == Data("kept more".utf8))
        // `nil` leaves the file as it is; a throw writes nothing.
        try await setup.folder.write("Notes/a.md") { _ in nil }
        struct Stop: Error {}
        await #expect(throws: Stop.self) { try await setup.folder.write("Notes/a.md") { _ in throw Stop() } }
        #expect(try await setup.folder.read("Notes/a.md") == Data("kept more".utf8))
    }

    @Test("a write outside the folder, and through a symlink, is refused and writes nothing")
    func outsideRefused() async throws {
        let setup = try await makeSetup()
        for path in ["../elsewhere/new.md", "Notes/../../elsewhere/new.md", "/etc/new.md"] {
            await #expect(throws: FileAccessError.self) { try await setup.folder.create(path, data: Data("x".utf8)) }
        }
        // A symlinked file and a symlinked folder both lead out of the vault.
        try FileManager.default.createSymbolicLink(
            at: setup.root.appending(path: "link.md"), withDestinationURL: setup.outside.appending(path: "other.md"))
        try FileManager.default.createSymbolicLink(
            at: setup.root.appending(path: "linked"), withDestinationURL: setup.outside)
        await #expect(throws: FileAccessError.self) {
            try await setup.folder.write("link.md") { _ in Data("overwritten".utf8) }
        }
        await #expect(throws: FileAccessError.self) {
            try await setup.folder.create("linked/new.md", data: Data("x".utf8))
        }
        await #expect(throws: FileAccessError.self) {
            try await setup.folder.create("linked/deeper/new.md", data: Data("x".utf8))
        }
        #expect(try Data(contentsOf: setup.outside.appending(path: "other.md")) == Data("secret".utf8))
        #expect(!FileManager.default.fileExists(atPath: setup.outside.appending(path: "new.md").path))
        #expect(!FileManager.default.fileExists(atPath: setup.outside.appending(path: "deeper").path))
    }

    @Test(
        "a plugin can't write into a folder the user chose for another plugin",
        .spec("plugin-sdk/write-outside-the-plugin-s-folders"))
    func otherPluginCannotWrite() async throws {
        let setup = try await makeSetup()
        let other = BookmarkFileAccess(pluginID: "b", bookmarks: storage)

        await #expect(throws: FileAccessError.notGranted("vault")) { _ = try await other.folder(id: "vault") }

        #expect(try await setup.folder.read("Notes/a.md") == Data("kept".utf8), "Nothing changed")
        #expect(!FileManager.default.fileExists(atPath: setup.root.appending(path: "Notes/new.md").path))
    }

    @Test("create makes a file and its folders, and refuses one that exists")
    func createRefusesExisting() async throws {
        let setup = try await makeSetup()
        try await setup.folder.create("Daily/2026/12-21.md", data: Data("new".utf8))
        #expect(try await setup.folder.read("Daily/2026/12-21.md") == Data("new".utf8))
        await #expect(throws: FileAccessError.exists("Notes/a.md")) {
            try await setup.folder.create("Notes/a.md", data: Data("replaced".utf8))
        }
        #expect(try await setup.folder.read("Notes/a.md") == Data("kept".utf8))
    }

    @Test("uniqueName adds -1, -2 when a name is taken")
    func uniqueNames() async throws {
        let setup = try await makeSetup()
        #expect(try await setup.folder.uniqueName(in: "Notes", base: "photo", extension: "jpg") == "photo.jpg")
        try await setup.folder.create("Notes/photo.jpg", data: Data())
        try await setup.folder.create("Notes/photo-1.jpg", data: Data())
        #expect(try await setup.folder.uniqueName(in: "Notes", base: "photo", extension: "jpg") == "photo-2.jpg")
        await #expect(throws: FileAccessError.self) {
            _ = try await setup.folder.uniqueName(in: "../elsewhere", base: "x", extension: "md")
        }
    }

    @Test("a plugin can't write into a hidden folder or to a hidden file, whatever its settings say")
    func hiddenRefused() async throws {
        let setup = try await makeSetup()
        for path in [".obsidian/plugins/x/main.js", ".obsidian/app.json", "Notes/.hidden.md", ".trash/a.md"] {
            await #expect(throws: FileAccessError.hidden(path)) {
                try await setup.folder.create(path, data: Data("x".utf8))
            }
            await #expect(throws: FileAccessError.hidden(path)) {
                try await setup.folder.write(path) { _ in Data("x".utf8) }
            }
        }
        #expect(
            !FileManager.default.fileExists(atPath: setup.root.appending(path: ".obsidian").path), "Nothing was made")
    }

    @Test("a note still in iCloud, shown by its placeholder, is not replaced by a new file")
    func placeholderMeansInCloud() async throws {
        let setup = try await makeSetup()
        try Data().write(to: setup.root.appending(path: "Notes/.later.md.icloud"))
        await #expect(throws: FileAccessError.inCloud("Notes/later.md")) {
            try await setup.folder.create("Notes/later.md", data: Data("new".utf8))
        }
        #expect(!FileManager.default.fileExists(atPath: setup.root.appending(path: "Notes/later.md").path))
    }
}
