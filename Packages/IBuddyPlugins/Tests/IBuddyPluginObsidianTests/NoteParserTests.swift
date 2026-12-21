import Foundation
import IBuddyPluginSDK
import Testing

@testable import IBuddyPluginObsidian

@Suite("Obsidian note parser")
struct NoteParserTests {
    private func kinds(_ note: ParsedNote) -> [BlockKind] { note.blocks.map(\.kind) }

    @Test("each kind of block is found with its lines")
    func blockKinds() {
        let note = NoteParser.parse(
            """
            # Trip

            Flights are booked.
            Hotel too.

            - [ ] Pack
            - [x] Passport

            Between the lists.

            - plain
            - list

            | Item | Cost |
            | --- | --- |
            | Hotel | 400 |

            ```swift
            let x = 1
            ```

            > [!warning] Visa
            > Needs a photo

            ![[scan.png]]
            """)

        #expect(kinds(note) == [.heading, .paragraph, .task, .paragraph, .list, .table, .code, .callout, .image])
        #expect(note.blocks[0].text == "Trip" && note.blocks[0].level == 1)
        #expect(note.blocks[1].text == "Flights are booked.\nHotel too.")
        #expect(note.blocks[1].location == Location(lineStart: 3, lineEnd: 4))
        #expect(note.blocks[2].text.contains("[x] Passport"))
        #expect(note.blocks[5].text.hasPrefix("| Item | Cost |"))
        #expect(note.blocks[6].text.hasPrefix("```swift") && note.blocks[6].text.hasSuffix("```"))
        #expect(note.blocks[7].text == "Visa (warning)\nNeeds a photo")
        #expect(note.blocks[8].text == "[image: scan]")
    }

    @Test("a list is a task list only when most of its items are tasks")
    func taskLists() {
        let mostlyTasks = NoteParser.parse("- [ ] a\n- [x] b\n- c")
        let mostlyPlain = NoteParser.parse("- a\n- b\n- [ ] c")

        #expect(kinds(mostlyTasks) == [.task])
        #expect(kinds(mostlyPlain) == [.list])
    }

    @Test("properties become metadata and are not part of the text")
    func frontmatter() {
        let note = NoteParser.parse(
            "---\ntitle: Lisbon\ntags: [travel, #2026]\naliases:\n  - Portugal\n  - PT\n---\nBody")

        #expect(note.frontmatter.failed == false)
        #expect(note.frontmatter.value("title") == "Lisbon")
        #expect(note.frontmatter.items("aliases") == ["Portugal", "PT"])
        #expect(note.tags == ["travel", "2026"])
        #expect(note.blocks.map(\.text) == ["Body"])
        #expect(note.blocks.first?.location.lineStart == 8, "Line numbers count the properties block")
    }

    @Test("a properties block that can't be read stays in the text and is counted")
    func malformedFrontmatter() {
        let note = NoteParser.parse("---\nthis is prose, not a property\n---\nBody")

        #expect(note.frontmatter.failed)
        #expect(note.frontmatter.properties.isEmpty)
        #expect(note.blocks.map(\.text).joined().contains("this is prose"))
        #expect(note.blocks.map(\.text).joined().contains("Body"))
    }

    @Test("a rule that never closes is not properties")
    func unterminatedFrontmatter() {
        let note = NoteParser.parse("---\nStill a note\nwith no end")

        #expect(note.frontmatter.failed)
        #expect(note.blocks.map(\.text).joined().contains("Still a note"))
    }

    @Test("Windows line endings read like any other")
    func windowsLineEndings() {
        let note = NoteParser.parse("# Title\r\n\r\nFirst line\r\nSecond line\r\n")

        #expect(note.hadWindowsLineEndings)
        #expect(note.blocks.map(\.text) == ["Title", "First line\nSecond line"])
        #expect(!note.blocks.map(\.text).joined().contains("\r"))
    }

    @Test("links, embeds, comments, highlights and block ids")
    func inlineSyntax() {
        let note = NoteParser.parse(
            """
            See [[Lisbon trip#Day 1|the first day]] and ==note this== %%private%% ![[visa.pdf]] #urgent ^plan-1
            %%a comment
            over two lines%%
            Next
            """)

        let text = note.blocks.first?.text ?? ""
        #expect(text.contains("See the first day and note this"))
        #expect(!text.contains("private") && !text.contains("=="))
        #expect(text.contains("[pdf: visa]"))
        #expect(!text.contains("^plan-1"))
        #expect(note.blockIDs["plan-1"] == 0)
        #expect(note.tags == ["urgent"])
        #expect(note.commentCount == 2)
        #expect(note.blocks.last?.text == "Next")
        let link = note.references.first { $0.kind == .link }
        #expect(link?.target == "Lisbon trip#Day 1" && link?.label == "the first day")
        #expect(note.references.contains { $0.kind == .embed && $0.target == "visa.pdf" })
    }

    @Test("a remote image is only a reference")
    func remoteImage() {
        let note = NoteParser.parse("![logo](https://example.com/logo.png)")

        #expect(note.blocks.first?.text == "[image: logo]")
        #expect(note.references.first?.isRemote == true)
    }

    @Test("a section runs to the next heading of the same level or higher")
    func sections() throws {
        let note = NoteParser.parse("# A\n\nx\n\n## B\n\ny\n\n### C\n\nz\n\n## D\n\nw")

        let range = try #require(note.blockRange(ofSection: "b"))
        #expect(note.blocks[range].map(\.text) == ["B", "y", "C", "z"])
        #expect(note.blockRange(ofSection: "A > B") == range)
        #expect(note.blockRange(ofSection: "Nothing") == nil)
    }
}

@Suite("Obsidian links")
struct VaultLinksTests {
    private let links = VaultLinks(paths: [
        "Trips/Lisbon trip.md", "Trips/Madrid.md", "Archive/Madrid.md", "Files/visa.png", "Zoë café.md",
    ])

    @Test("a name matches with or without its extension and ignores case")
    func byName() {
        #expect(links.resolve("lisbon trip", from: "Index.md") == "Trips/Lisbon trip.md")
        #expect(links.resolve("Lisbon trip.md#Day 1", from: "Index.md") == "Trips/Lisbon trip.md")
        #expect(links.resolve("visa.png", from: "Index.md") == "Files/visa.png")
    }

    @Test("a heading alone points at the note itself")
    func sameNote() {
        #expect(links.resolve("#Day 1", from: "Trips/Lisbon trip.md") == "Trips/Lisbon trip.md")
    }

    @Test("with two matches the note's own folder wins, then the shortest path")
    func ambiguity() {
        #expect(links.resolve("Madrid", from: "Trips/Lisbon trip.md") == "Trips/Madrid.md")
        #expect(links.resolve("Madrid", from: "Archive/Old.md") == "Archive/Madrid.md")
    }

    @Test("a link to nothing is unresolved")
    func unresolved() {
        #expect(links.resolve("Nothing here", from: "Index.md") == nil)
    }

    @Test("decomposed and composed names are the same name")
    func normalization() {
        let decomposed = "Zoe\u{0308} cafe\u{0301}"
        let composed = "Zo\u{00EB} caf\u{00E9}"
        #expect(Array(decomposed.unicodeScalars) != Array(composed.unicodeScalars), "The two spellings differ in bytes")
        #expect(links.resolve(decomposed, from: "Index.md") == "Zoë café.md")
        let fromDisk = VaultLinks(paths: [VaultFiles.canonical(decomposed + ".md")])
        #expect(fromDisk.paths.map { Array($0.unicodeScalars) } == [Array((composed + ".md").unicodeScalars)])
    }
}

@Suite("Obsidian vault settings")
struct VaultSettingsTests {
    @Test("a vault without settings files has Obsidian's defaults")
    func defaults() {
        let settings = VaultSettings()

        #expect(settings.attachmentFolder == "" && settings.linkFormat == "shortest")
        #expect(settings.usesMarkdownLinks == false && settings.dailyNotesFormat == "YYYY-MM-DD")
    }

    @Test("settings files are read, and a broken one is ignored")
    func read() {
        let app = Data(#"{"attachmentFolderPath":"Files","newLinkFormat":"relative","useMarkdownLinks":true}"#.utf8)
        let daily = Data(#"{"folder":"Daily","format":"DD-MM-YYYY"}"#.utf8)

        let settings = VaultSettings(app: app, dailyNotes: daily)

        #expect(settings.attachmentFolder == "Files" && settings.linkFormat == "relative")
        #expect(settings.usesMarkdownLinks)
        #expect(settings.dailyNotesFolder == "Daily" && settings.dailyNotesFormat == "DD-MM-YYYY")
        #expect(VaultSettings(app: Data("not json".utf8)) == VaultSettings())
    }
}
