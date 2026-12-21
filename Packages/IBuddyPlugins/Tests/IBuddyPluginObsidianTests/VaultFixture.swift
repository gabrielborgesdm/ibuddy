import CoreGraphics
import Foundation
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import IBuddyPluginObsidian

/// Deletes a temporary folder when the last copy of the fixture that uses it goes away.
final class TemporaryFolder: Sendable {
    let url: URL

    init(_ url: URL) { self.url = url }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// A small vault written to a temporary folder, with the plugin connected to it through the real file access and
/// the real retrieval engine (words only: no search model).
///
/// Everything in it is made up for the tests.
struct VaultFixture {
    let root: URL
    let outside: URL
    /// The temporary folder that holds the vault, the outside folder and the engine's files.
    let base: URL
    private let cleanup: TemporaryFolder
    let engine: KnowledgeEngine
    let context: TestPluginContext
    let plugin: ObsidianPlugin
    let connector: any SourceConnector
    /// What an approved call reads the conversation's files through, as the agent gives it.
    var conversationFiles: any ConversationFileReading = UnavailableConversationFiles()

    static let notes: [String: String] = [
        "Trips/Lisbon trip.md": """
        ---
        tags: [travel]
        ---
        # Lisbon trip

        The return flight is on 14 March at 18:40.

        ## Budget

        | Item | Cost |
        | --- | --- |
        | Hotel | 400 |
        | Flights | 220 |

        ## Packing

        - [x] Passport
        - [ ] Charger

        ![[visa.png]]
        """,
        "Rent 2026.md": "# Rent 2026\n\nThe apartment lease renews in July, rent is 950 per month.\n",
        "Daily/2026-03-01.md": "# Saturday\n\nMet Rita about the zebra project.\n",
    ]

    /// Makes the vault, connects it and waits for it to be indexed.
    static func make(connect: Bool = true) async throws -> Self {
        let base = FileManager.default.temporaryDirectory.appending(path: "obsidian-tests-\(UUID().uuidString)")
        let root = base.appending(path: "Personal")
        let outside = base.appending(path: "Outside")
        let fm = FileManager.default
        try fm.createDirectory(at: root.appending(path: ".obsidian"), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appending(path: "Files"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appending(path: ".obsidian/app.json"))
        for (path, text) in notes {
            let url = root.appending(path: path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        // Eight small pictures and a note that shows them.
        for number in 1...8 {
            try Self.png(color: Double(number) / 10).write(to: root.appending(path: "Files/picture\(number).png"))
        }
        try Data(
            (["# Pictures", "Eight pictures of the trip."] + (1...8).map { "![[picture\($0).png]]" }).joined(
                separator: "\n\n"
            ).utf8
        ).write(to: root.appending(path: "Pictures.md"))
        try Data("secret text outside the vault".utf8).write(to: outside.appending(path: "secret.md"))
        try fm.createSymbolicLink(
            at: root.appending(path: "escape.md"), withDestinationURL: outside.appending(path: "secret.md"))
        try fm.createSymbolicLink(at: root.appending(path: "Escape folder"), withDestinationURL: outside)
        return try await open(root: root, outside: outside, base: base, connect: connect)
    }

    /// Connects the plugin to the vault at `root`, through the real file access and the real engine.
    static func open(
        root: URL, outside: URL, base: URL, connect: Bool = true,
        conversationFiles: any ConversationFileReading = UnavailableConversationFiles()
    ) async throws -> Self {
        let engine = KnowledgeEngine(directory: base.appending(path: "engine"))
        let storage = InMemoryStorage()
        let files = BookmarkFileAccess(
            pluginID: ObsidianPlugin.manifest.id, bookmarks: storage,
            textCacheDirectory: base.appending(path: "text-cache"))
        let context = TestPluginContext(
            pluginID: ObsidianPlugin.manifest.id, storage: storage,
            knowledge: engine.index(for: ObsidianPlugin.manifest.id), files: files)
        let plugin = ObsidianPlugin(context: context)
        let connector = try #require(plugin.sourceConnectors().first)
        let fixture = Self(
            root: root, outside: outside, base: base, cleanup: TemporaryFolder(base), engine: engine, context: context,
            plugin: plugin, connector: connector, conversationFiles: conversationFiles)
        if connect {
            _ = try await connector.connect(folder: root)
            await engine.waitForIdle()
        }
        return fixture
    }

    /// A small flat picture.
    static func png(color: Double) throws -> Data {
        let context = try #require(
            CGContext(
                data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: color, green: 0.5, blue: 1 - color, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let output = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    func tool(_ name: String) async throws -> any AssistantTool {
        try #require(await plugin.tools().first { $0.name == name })
    }

    /// Runs a tool the way the agent does.
    ///
    /// A tool that isn't read-only is asked for its confirmation first, with what
    /// the user edited when they edited anything, and runs with the text it showed as the one the user approved. A
    /// call the tool can't describe ends as the agent ends it: with the message the model reads.
    func run(
        _ name: String, _ arguments: [String: JSONValue], context: ToolContext = ToolContext(), approving: Bool = true,
        edits: ConfirmationEdits? = nil
    ) async throws -> ToolOutput {
        let tool = try await tool(name)
        var context = context
        if tool.effect != .read, approving {
            if edits != nil { context = context.editing(edits) }
            do {
                context = context.approving(
                    try await tool.confirmation(for: .object(arguments), context: context)?.summary,
                    files: conversationFiles)
            } catch {
                return .error(error.localizedDescription)
            }
        }
        return try await tool.run(.object(arguments), context)
    }
}

extension ToolOutput {
    /// The model's view of the output as a JSON object.
    var object: [String: JSONValue] { forModel.objectValue ?? [:] }
    /// The model's view of the output as JSON text.
    var jsonText: String { (try? JSONEncoder().encode(forModel)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "" }
    var errorText: String? { isError ? object["error"]?.stringValue : nil }
}
