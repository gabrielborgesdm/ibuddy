import Foundation
import IBuddyPluginSDK
import Testing

@testable import IBuddyAgent

@Suite("Citation ledger")
struct CitationLedgerTests {
    private func citation(_ key: String, document: String = "visa.md", section: String? = nil) -> SourceCitation {
        SourceCitation(
            key: key, kind: .note, title: "Visa", sourceID: "vault", documentID: document, section: section)
    }

    @Test("keys in the tool's text become the ids the turn issued")
    func keysBecomeIDs() throws {
        let ledger = CitationLedger()

        let issued = ledger.issue(
            [citation("k1"), citation("k10", document: "other.md")], pluginID: "obsidian",
            in: "a [Visa](ibuddy-source://k1) b [Other](ibuddy-source://k10).")

        #expect(issued.new.count == 2)
        let first = try #require(issued.new.first?.id)
        let second = try #require(issued.new.last?.id)
        #expect(first != second)
        #expect(issued.text == "a [Visa](ibuddy-source://\(first)) b [Other](ibuddy-source://\(second)).")
        #expect(!issued.text.contains("k1"), "No key is left, and k1 doesn't touch k10")
    }

    @Test("the same document is the same id for the whole turn")
    func sameDocumentSameID() {
        let ledger = CitationLedger()

        let first = ledger.issue([citation("a")], pluginID: "obsidian", in: "ibuddy-source://a")
        let second = ledger.issue([citation("b")], pluginID: "obsidian", in: "ibuddy-source://b")

        #expect(first.new.count == 1 && second.new.isEmpty)
        #expect(first.text == second.text)
    }

    @Test("a link with a key the tool didn't declare is left as it is")
    func undeclaredKey() {
        let ledger = CitationLedger()

        let issued = ledger.issue([citation("k1")], pluginID: "obsidian", in: "ibuddy-source://secret")

        #expect(issued.text == "ibuddy-source://secret")
    }
}
