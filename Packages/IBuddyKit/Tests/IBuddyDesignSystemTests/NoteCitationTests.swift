import Foundation
import IBuddyCore
import Testing

@testable import IBuddyDesignSystem

@Suite("Note citations in an answer")
struct NoteCitationTests {
    private let ledger = IBSourceLedger(titles: ["s1abc": "Visa checklist"])

    @Test("an id the turn issued becomes a chip with the ledger's title")
    func issuedIDIsAChip() {
        let found = Citations.extract(
            "The visa needs a photo ([A different title](ibuddy-source://s1abc)).", ledger: ledger)

        #expect(
            found.links == [.source(id: "s1abc", title: "Visa checklist")], "The title is the ledger's, not the model's"
        )
        #expect(found.text == "The visa needs a photo.")
    }

    @Test("an id that is not in the ledger renders as plain text", .spec("chat/faked-note-citation"))
    func unknownIDIsPlainText() {
        let found = Citations.extract(
            "See ([Salary notes](ibuddy-source://zzz999)) and [the plan](ibuddy-source://qqq).", ledger: ledger)

        #expect(found.links.isEmpty, "Nothing that opens")
        #expect(!found.text.contains("ibuddy-source"))
        #expect(found.text.contains("Salary notes") && found.text.contains("the plan"))
    }

    @Test("an empty ledger turns every source link into its label")
    func emptyLedger() {
        let found = Citations.extract("([Visa checklist](ibuddy-source://s1abc))", ledger: IBSourceLedger())

        #expect(found.links.isEmpty)
        #expect(found.text == "Visa checklist")
    }

    @Test("web citations still work next to note citations, in order, once each")
    func mixed() throws {
        let found = Citations.extract(
            "A ([x](ibuddy-source://s1abc)) B ([apple.com](https://www.apple.com/)) C ([x](ibuddy-source://s1abc)).",
            ledger: ledger)

        #expect(
            found.links == [
                .source(id: "s1abc", title: "Visa checklist"),
                .web(try #require(URL(string: "https://www.apple.com/"))),
            ])
    }

    @Test("a note item has an id and no web address")
    func item() {
        let item = SourceItem(sourceID: "s1abc", kind: .note, title: "Visa checklist", location: "Documents")

        #expect(item.sourceID == "s1abc")
        #expect(item.title == "Visa checklist" && item.detail == "Documents")
        #expect(SourceItem(url: URL(string: "https://apple.com")!, title: "Apple").sourceID == nil)
    }

    // MARK: Links by path

    private let pathLedger = IBSourceLedger(
        titles: ["k1": "Senhas", "k2": "Contas mensais"],
        paths: [
            SourcePath.normalized("Notes/Senhas.md"): "k1",
            SourcePath.normalized("Finance/Contas mensais.md"): "k2",
        ], normalize: SourcePath.normalized)

    @Test(
        "a link to a path the turn found is a chip, however the path is written", .spec("chat/note-cited-by-its-path"))
    func pathLinkIsAChip() {
        for link in [
            "[Senhas](Notes/Senhas.md)", "[the note](<Finance/Contas mensais.md>)",
            "[Contas](Finance/Contas%20mensais.md)", "([Senhas](Notes/Senhas.md))",
        ] {
            let found = Citations.extract("Look at \(link) now.", ledger: pathLedger)
            #expect(found.links.count == 1, "\(link)")
            #expect(!found.text.contains("]("), "\(link)")
        }
        let found = Citations.extract("See [x](Finance/Contas%20mensais.md).", ledger: pathLedger)
        #expect(found.links == [.source(id: "k2", title: "Contas mensais")], "The title is the ledger's")
    }

    @Test("a link to a path the turn didn't find is its text, and opens nothing", .spec("chat/note-cited-by-its-path"))
    func outsidePathIsText() {
        let found = Citations.extract(
            "See [secrets](Private/Secrets.md) and [site](https://example.com/a.md).", ledger: pathLedger)

        #expect(found.text.contains("secrets") && !found.text.contains("Private/Secrets.md"))
        #expect(found.links.isEmpty && found.text.contains("https://example.com/a.md"), "A web link is left alone")
    }

    @Test("two notes whose paths differ only in case each resolve to their own id")
    func caseSensitivePaths() {
        let ledger = IBSourceLedger(
            titles: ["k1": "A", "k2": "a"],
            paths: [SourcePath.normalized("A.md"): "k1", SourcePath.normalized("a.md"): "k2"],
            normalize: SourcePath.normalized)

        #expect(ledger.id(forPath: "A.md") == "k1" && ledger.id(forPath: "a.md") == "k2")
        #expect(ledger.id(forPath: "./A.md") == "k1", "Written differently, still exact")
        #expect(ledger.id(forPath: "a%2Emd") == "k2")
        let found = Citations.extract("[x](A.md) and [y](a.md)", ledger: ledger)
        #expect(found.links == [.source(id: "k1", title: "A"), .source(id: "k2", title: "a")])
        // Only one path matches ignoring case: a model's changed case still finds it. With two, it finds neither.
        let single = IBSourceLedger(
            titles: ["k1": "Senhas"], paths: [SourcePath.normalized("Notes/Senhas.md"): "k1"],
            normalize: SourcePath.normalized)
        #expect(single.id(forPath: "notes/senhas.md") == "k1")
        #expect(ledger.id(forPath: "A.MD") == nil)
    }

    @Test("an image is left for the image renderer")
    func imageUntouched() {
        let found = Citations.extract("![Passport](Attachments/passport.png)", ledger: pathLedger)

        #expect(found.text.contains("![Passport](Attachments/passport.png)"))
        #expect(found.links.isEmpty)
    }

    @Test(
        "a link with https:// in front of the source id still opens the note's chip",
        .spec("chat/note-link-with-https-in-front"))
    func httpsInFront() {
        let ledger = IBSourceLedger(titles: ["s1jw": "Roteiro de viagem"])

        let found = Citations.extract("Veja o roteiro ([roteiro](https://ibuddy-source://s1jw)).", ledger: ledger)

        #expect(found.links == [.source(id: "s1jw", title: "Roteiro de viagem")])
        #expect(!found.text.contains("ibuddy-source") && !found.text.contains("]("))
    }

    @Test(
        "note citations are never raw while the answer streams, and are chips once they have arrived",
        .spec("chat/note-citations-never-show-raw-while-streaming"))
    @MainActor
    func neverRawWhileStreaming() {
        let ledger = IBSourceLedger(
            titles: ["n1": "Lisbon trip"], paths: [SourcePath.normalized("Trips/Lisbon trip.md"): "n1"],
            normalize: SourcePath.normalized)
        let deltas = [
            "The flight is on 14 March ", "(", "[Lisbon trip", "](ibuddy-source", "://n1", ")",
            ") and the hotel is in Lisbon ([Lisbon](",
            "Trips/Lisbon%20trip.md", ")).",
        ]
        var answer = ""
        for delta in deltas {
            answer += delta
            let shown = Citations.extract(MarkdownPreparation.prepare(answer, isStreaming: true), ledger: ledger)
            for marker in ["](", "([", "ibuddy-source", "Trips/"] {
                #expect(!shown.text.contains(marker), "After “\(answer)”, the reader sees “\(shown.text)”")
            }
        }
        let done = Citations.extract(MarkdownPreparation.prepare(answer, isStreaming: false), ledger: ledger)
        #expect(done.links == [.source(id: "n1", title: "Lisbon trip")], "Once fully arrived, the chip")
        #expect(!done.text.contains("]("))
    }
}
