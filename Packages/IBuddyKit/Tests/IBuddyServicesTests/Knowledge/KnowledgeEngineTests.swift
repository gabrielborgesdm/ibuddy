import Foundation
import IBuddyPluginSDK
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("Knowledge engine")
struct KnowledgeEngineTests {  // swiftlint:disable:this type_body_length
    // MARK: Ownership

    @Test(
        "another plugin can't search, reindex or remove a plugin's source",
        .spec("knowledge/another-plugin-can-t-search-the-vault"))
    func ownerIsolation() async throws {
        let (engine, _) = makeEngine()
        let owner = engine.index(for: "plugin.a")
        let other = engine.index(for: "plugin.b")
        let source = MemorySource(id: "notes")
        await source.put("trip.md", text: "The zebra flight leaves on Tuesday")
        try await owner.register(source)
        await engine.waitForIdle()

        #expect(try await owner.search(SearchRequest(query: "zebra")).hits.count == 1)
        #expect(try await other.search(SearchRequest(query: "zebra")).hits.isEmpty)
        #expect(await other.sourceIDs().isEmpty)
        #expect(await other.status(of: "notes") == nil)
        await #expect(throws: KnowledgeError.unknownSource("notes")) { try await other.reindex(sourceID: "notes") }
        await #expect(throws: KnowledgeError.unknownSource("notes")) { try await other.unregister(sourceID: "notes") }
        await #expect(throws: KnowledgeError.sourceIDTaken("notes")) {
            try await other.register(MemorySource(id: "notes"))
        }
        #expect(await engine.ownedSources(of: "plugin.b").isEmpty)
        #expect(await engine.ownedSources(of: "plugin.a").map(\.id) == ["notes"])
    }

    @Test("each owner has its own index file")
    func separateFiles() async throws {
        let (engine, directory) = makeEngine()
        for owner in ["plugin.a", "plugin.b"] {
            let source = MemorySource(id: "source-\(owner)")
            await source.put("a.md", text: "hello")
            try await engine.index(for: owner).register(source)
        }
        await engine.waitForIdle()
        let folders = try FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "knowledge").path)
        #expect(folders.count == 2)
    }

    @Test("a source the user keeps on the device is reported to the agent as such")
    func ownedPolicy() async throws {
        let (engine, _) = makeEngine()
        let source = MemorySource(id: "vault")
        try await engine.index(for: "plugin.a").register(source)
        #expect(await engine.ownedSources(of: "plugin.a").first?.dataPolicy.cloudAllowed == true)
        try await engine.setCloudAllowed(false, sourceID: "vault")
        let owned = await engine.ownedSources(of: "plugin.a")
        #expect(owned.first?.dataPolicy.cloudAllowed == false && owned.first?.trust == .untrusted)
    }

    // MARK: Chunking

    private func table(rows: Int) -> String {
        (["| item | cost |", "| --- | --- |"] + (1...rows).map { "| thing \($0) | \($0 * 10) |" }).joined(
            separator: "\n")
    }

    @Test("a table, list, task list, code block and callout are never split")
    func atomicBlocksStayWhole() {
        let table = table(rows: 12)
        let list = (1...30).map { "- item \($0) with some words to make it longer" }.joined(separator: "\n")
        let document = SourceDocument(
            id: "a", title: "Budget", format: "markdown", modified: .now, contentHash: "x",
            blocks: [
                Block(kind: .heading, text: "Trip", level: 1),
                Block(kind: .paragraph, text: String(repeating: "word ", count: 220)),
                Block(kind: .table, text: table),
                Block(kind: .list, text: list),
                Block(kind: .task, text: "- [x] one\n- [ ] two"),
                Block(kind: .code, text: (1...40).map { "line \($0)" }.joined(separator: "\n")),
                Block(kind: .callout, text: "> [!note] Title\n> body"),
            ])
        let chunks = Chunker.chunks(for: document)
        for block in document.blocks where block.kind.isAtomic {
            let holders = chunks.filter { $0.text.contains(block.text) }
            #expect(holders.count == 1, "\(block.kind) is in exactly one passage, whole")
        }
        #expect(chunks.allSatisfy { $0.header.hasPrefix("Budget") })
        #expect(chunks.first { $0.text.contains("| thing 12 |") }?.headingPath == ["Trip"])
    }

    @Test("a table over 4,000 characters is cut between rows and repeats its header row")
    func hugeTableIsCutAtRows() {
        let big = table(rows: 400)
        let document = SourceDocument(
            id: "a", title: "T", format: "markdown", modified: .now, contentHash: "x",
            blocks: [Block(kind: .table, text: big)])
        let chunks = Chunker.chunks(for: document)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.text.hasPrefix("| item | cost |\n| --- | --- |") })
        let rows = chunks.flatMap { $0.text.split(separator: "\n") }.filter { $0.contains("thing") }
        #expect(rows.count == 400, "no row is lost or cut in the middle")
        #expect(chunks.allSatisfy { $0.text.count <= 4_100 })
    }

    @Test("the header carries the title, heading path and the properties the source marks")
    func headerIsDeterministic() {
        let document = SourceDocument(
            id: "a", title: "Lisbon trip", format: "markdown", modified: .now, contentHash: "x",
            metadata: ["tags": "travel", "ignored": "x"], headerKeys: ["tags"],
            blocks: [
                Block(kind: .heading, text: "Flights", level: 1), Block(kind: .heading, text: "Return", level: 2),
                Block(kind: .paragraph, text: "Back on 14 March."),
            ])
        #expect(
            Chunker.chunks(for: document).first?.header
                == "Lisbon trip \u{203A} Flights \u{203A} Return \u{00B7} tags: travel")
    }

    // MARK: Search

    @Test(
        "an exact code is the first result, with and without the search model", .spec("knowledge/exact-code-is-found"))
    func exactCode() async throws {
        for state in [SearchModelState.notDownloaded, .ready] {
            let (engine, _) = makeEngine(model: FakeSearchModel(state))
            let index = engine.index(for: "plugin.a")
            let source = MemorySource(id: "notes")
            await source.put("travel.md", text: "Flights are booked. The booking code is XK7Q2P for both of us.")
            await source.put("food.md", text: "Pasta recipes and tomato sauce with fresh basil.")
            await source.put("work.md", text: "Quarterly planning meeting notes about the roadmap.")
            try await index.register(source)
            await engine.waitForIdle()

            let results = try await index.search(SearchRequest(query: "XK7Q2P"))
            #expect(results.hits.first?.documentID == "travel.md", "state: \(state)")
            #expect(results.hits.first?.semantic == (state == .ready))
            #expect((results.wordsOnlyReason == nil) == (state == .ready))
        }
    }

    @Test("a query under three characters still finds the passage")
    func shortQuery() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "Return flight on 14 March at noon.")
        await source.put("b.md", text: "Nothing about that here, only pasta.")
        try await index.register(source)
        await engine.waitForIdle()
        let hits = try await index.search(SearchRequest(query: "14")).hits
        #expect(hits.map(\.documentID) == ["a.md"])
    }

    @Test("words are matched without accents or capitals")
    func accentsIgnored() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "Atenção: o voo de volta é às 14h.")
        try await index.register(source)
        await engine.waitForIdle()
        #expect(try await index.search(SearchRequest(query: "ATENCAO voo")).hits.first?.documentID == "a.md")
    }

    @Test("a search says why it matched words only, and returns one passage per document for notes")
    func wordsOnlyReasonAndCap() async throws {
        let (engine, _) = makeEngine(model: FakeSearchModel(.downloading(receivedBytes: 1, totalBytes: 2)))
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        let long = (1...40).map { "Paragraph \($0) about lisbon and the long trip with plenty of words." }.joined(
            separator: "\n\n")
        await source.put("a.md", text: long)
        try await index.register(source)
        await engine.waitForIdle()
        let note = try await index.search(SearchRequest(query: "lisbon", kind: .note))
        #expect(note.hits.count == 1)
        #expect(note.wordsOnlyReason == .modelDownloading)
        let passages = try await index.search(SearchRequest(query: "lisbon", kind: .passage))
        #expect(passages.hits.count == 2)
    }

    @Test("filters limit the search to a folder, a tag and a kind of block")
    func filters() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put(
            "Trips/a.md", blocks: [Block(kind: .paragraph, text: "zebra plan")], metadata: ["tags": "travel, fun"])
        await source.put("Work/b.md", blocks: [Block(kind: .table, text: "| zebra | 1 |\n| --- | --- |\n| x | 2 |")])
        try await index.register(source)
        await engine.waitForIdle()
        #expect(
            try await index.search(SearchRequest(query: "zebra", folder: "Trips")).hits.map(\.documentID) == [
                "Trips/a.md"
            ])
        #expect(
            try await index.search(SearchRequest(query: "zebra", tag: "#travel")).hits.map(\.documentID) == [
                "Trips/a.md"
            ])
        #expect(
            try await index.search(SearchRequest(query: "zebra", blockKind: .table)).hits.map(\.documentID) == [
                "Work/b.md"
            ])
    }

    // MARK: Freshness and deletion

    @Test("an edited file is indexed again and a deleted one is removed")
    func incrementalUpdates() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "Original text about giraffes.")
        await source.put("b.md", text: "A note about elephants.")
        try await index.register(source)
        await engine.waitForIdle()
        #expect(try await index.search(SearchRequest(query: "giraffes")).hits.count == 1)

        await source.put("a.md", text: "Rewritten text about penguins now.")
        await source.remove("b.md")
        await engine.index(sourceID: "notes")

        #expect(try await index.search(SearchRequest(query: "penguins")).hits.count == 1)
        #expect(try await index.search(SearchRequest(query: "giraffes")).hits.isEmpty)
        #expect(try await index.search(SearchRequest(query: "elephants")).hits.isEmpty)
        #expect(await engine.statuses().first?.counts == ["text": 1])
    }

    @Test("reindexing one path adds, changes and removes only that document, and only for its owner")
    func reindexOneDocument() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "Original text about giraffes.")
        await source.put("b.md", text: "A note about elephants.")
        try await index.register(source)
        await engine.waitForIdle()

        await source.put("a.md", text: "Rewritten text about penguins now.")
        await source.put("c.md", text: "A new note about otters.")
        await source.remove("b.md")
        try await index.reindex(sourceID: "notes", path: "a.md")
        try await index.reindex(sourceID: "notes", path: "c.md")
        #expect(try await index.search(SearchRequest(query: "penguins")).hits.map(\.documentID) == ["a.md"])
        #expect(try await index.search(SearchRequest(query: "otters")).hits.map(\.documentID) == ["c.md"])
        #expect(try await index.search(SearchRequest(query: "giraffes")).hits.isEmpty)
        // b.md is gone from the source but was not asked for, so it is still indexed until the next full pass.
        #expect(try await index.search(SearchRequest(query: "elephants")).hits.count == 1)
        try await index.reindex(sourceID: "notes", path: "b.md")
        #expect(try await index.search(SearchRequest(query: "elephants")).hits.isEmpty)

        let other = engine.index(for: "plugin.b")
        await #expect(throws: KnowledgeError.unknownSource("notes")) {
            try await other.reindex(sourceID: "notes", path: "a.md")
        }
    }

    @Test("disconnecting deletes the index")
    func unregisterDeletes() async throws {
        let (engine, directory) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "Remember the zebra.")
        try await index.register(source)
        await engine.waitForIdle()
        try await index.unregister(sourceID: "notes")
        #expect(try await index.search(SearchRequest(query: "zebra")).hits.isEmpty)
        #expect(await engine.statuses().isEmpty)
        // A source registered again starts from nothing.
        try await index.register(MemorySource(id: "notes"))
        await engine.waitForIdle()
        #expect(try await index.search(SearchRequest(query: "zebra")).hits.isEmpty)
        _ = directory
    }

    @Test("vectors are added when the model becomes ready")
    func meaningAddedLater() async throws {
        let model = FakeSearchModel(.notDownloaded)
        let (engine, _) = makeEngine(model: model)
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "The return flight is on 14 March.")
        try await index.register(source)
        await engine.waitForIdle()
        #expect(try await index.search(SearchRequest(query: "flight")).hits.first?.semantic == false)
        model.set(.ready)
        await engine.index(sourceID: "notes")
        let results = try await index.search(SearchRequest(query: "return flight"))
        #expect(results.hits.first?.semantic == true && results.wordsOnlyReason == nil)
    }

    @Test("line endings and Unicode forms are normalized before indexing")
    func normalization() async throws {
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.a")
        let source = MemorySource(id: "notes")
        await source.put("a.md", text: "First line\r\nCafe\u{301} com a\u{E7}ucar\r\n")
        try await index.register(source)
        await engine.waitForIdle()
        let hit = try #require(try await index.search(SearchRequest(query: "caf\u{E9}")).hits.first)
        #expect(!hit.excerpt.contains("\r") && hit.excerpt.contains("Caf\u{E9}"))
    }

    // MARK: Generic

    @Test("the engine's sources name nothing that belongs to one kind of source")
    func engineIsGeneric() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/IBuddyServices/Knowledge")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        let forbidden = try Regex("obsidian|wikilink|frontmatter|vault|alias|folderSource").ignoresCase()
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.firstMatch(of: forbidden) == nil, "\(file.lastPathComponent) names something source specific")
        }
    }

    @Test("a plain folder of text files runs on the same engine")
    func plainFolderSource() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "plain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "Invoice for the new bicycle, total 420 euros.".write(
            to: folder.appending(path: "invoice.txt"), atomically: true, encoding: .utf8)
        try "Shopping list: milk, eggs.".write(
            to: folder.appending(path: "list.txt"), atomically: true, encoding: .utf8)
        let (engine, _) = makeEngine()
        let index = engine.index(for: "plugin.folders")
        try await index.register(PlainFolderSource(folder: folder))
        await engine.waitForIdle()
        let results = try await index.search(SearchRequest(query: "bicycle invoice"))
        #expect(results.hits.first?.documentID == "invoice.txt")
        #expect(results.hits.first?.title == "invoice")
    }
}

/// A source that is only a folder of text and Markdown files: no structure, no properties.
struct PlainFolderSource: KnowledgeSource {
    let folder: URL
    var id: String { "folder-" + folder.lastPathComponent }
    var name: String { folder.lastPathComponent }
    var dataPolicy: DataPolicy { .onDeviceOnly }
    var trust: OutputTrust { .untrusted }

    func inventory() async throws -> [DocumentStamp] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard
            let walker = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        else { return [] }
        let base = folder.resolvingSymlinksInPath().path + "/"
        var stamps: [DocumentStamp] = []
        while let url = walker.nextObject() as? URL {
            guard ["txt", "md"].contains(url.pathExtension) else { continue }
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isRegularFile == true else { continue }
            let path = String(url.resolvingSymlinksInPath().path.dropFirst(base.count))
            stamps.append(
                DocumentStamp(id: path, size: values.fileSize ?? 0, modified: values.contentModificationDate ?? .now))
        }
        return stamps.sorted { $0.id < $1.id }
    }

    func load(_ documentID: String) async throws -> SourceDocument {
        let text: String
        do {
            text = try String(contentsOf: folder.appending(path: documentID), encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            throw SourceReadError.missing
        }
        return SourceDocument(
            id: documentID, title: ((documentID as NSString).lastPathComponent as NSString).deletingPathExtension,
            format: "text", modified: .now, contentHash: String(text.hashValue),
            blocks: [Block(kind: .paragraph, text: text)])
    }
}
