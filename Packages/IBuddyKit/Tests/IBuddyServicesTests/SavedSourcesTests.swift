import Foundation
import IBuddyCore
import Testing

@testable import IBuddyServices

@Suite("Saved sources")
struct SavedSourcesTests {
    @Test("notes and web pages are saved together and read back apart")
    func roundTrip() throws {
        let address = try #require(URL(string: "https://apple.com/"))
        let page = try #require(WebCitation(url: address, title: "Apple"))
        let note = NoteCitation(
            id: "s1abc", kind: .note, title: "Visa", pluginID: "obsidian", sourceID: "vault", documentID: "visa.md",
            section: "Documents")

        let data = SavedSources.encode([page], notes: [note])

        #expect(SavedSources.decode(data) == [page])
        #expect(SavedSources.decodeNotes(data) == [note])
    }

    @Test("what older builds saved still reads")
    func older() throws {
        let data = Data(#"[{"url":"https://apple.com/","title":"Apple"}]"#.utf8)

        #expect(SavedSources.decode(data).count == 1)
        #expect(SavedSources.decodeNotes(data).isEmpty)
    }
}
