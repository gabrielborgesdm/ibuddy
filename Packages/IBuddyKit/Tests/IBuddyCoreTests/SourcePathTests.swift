import Foundation
import Testing

@testable import IBuddyCore

@Suite("Source paths")
struct SourcePathTests {
    private func citation(_ id: String, _ path: String) -> NoteCitation {
        NoteCitation(id: id, kind: .note, title: id, pluginID: "p", sourceID: "s", documentID: path)
    }

    @Test("an accented path is linked whether the link is escaped or not")
    func accentedPath() {
        let all = [citation("a1", "Notas/Endereço.md"), citation("b2", "Notas/Outra.md")]

        #expect(NoteCitation.linked(all, in: "Veja [x](Notas/Endere%C3%A7o.md).").map(\.id) == ["a1"], "Escaped")
        #expect(NoteCitation.linked(all, in: "Veja [x](Notas/Endereço.md).").map(\.id) == ["a1"], "Not escaped")
        // The decomposed form (c + combining cedilla) is the same path.
        #expect(NoteCitation.linked(all, in: "Veja [x](Notas/Endere\u{63}\u{327}o.md).").map(\.id) == ["a1"])
        #expect(NoteCitation.linked(all, in: "Veja [x](notas/ENDEREÇO.md).").map(\.id) == ["a1"], "Case is folded")
        // The note's own path is stored escaped, the text is not.
        let escapedStored = [citation("c3", "Notas/Endere%C3%A7o.md")]
        #expect(NoteCitation.linked(escapedStored, in: "[x](Notas/Endereço.md)").map(\.id) == ["c3"])
    }

    @Test("an id link is found whatever its case, and a stray percent does not hide it")
    func idLink() {
        let all = [citation("A1", "A.md")]

        #expect(NoteCitation.linked(all, in: "[x](ibuddy-source://a1)").map(\.id) == ["A1"])
        #expect(NoteCitation.linked(all, in: "100% sure [x](ibuddy-source://A1)").map(\.id) == ["A1"])
        #expect(NoteCitation.linked(all, in: "No link here.").isEmpty)
    }

    @Test("the ledger's key and the citation's match use the same normalization")
    func sharedNormalization() {
        #expect(SourcePath.normalized("<./Notas/Endere%C3%A7o.md>") == SourcePath.normalized("/Notas/Endereço.md"))
        #expect(SourcePath.normalized("A.md") != SourcePath.normalized("a.md"), "Case is kept in the key")
        #expect(SourcePath.folded("A.md") == SourcePath.folded("a.md"))
    }
}
