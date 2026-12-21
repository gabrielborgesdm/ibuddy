import Foundation
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

@Suite("Markdown syntax styling")
struct MarkdownSyntaxStylerTests {
    /// The text each span of `role` covers.
    private func covered(_ role: MarkdownSyntaxStyler.Role, in text: String) -> [String] {
        let characters = Array(text)
        return MarkdownSyntaxStyler.spans(in: text).filter { $0.role == role }.map {
            String(characters[$0.range])
        }
    }

    @Test("a heading is bold and its marks are tinted", .spec("design-system/syntax-styling"))
    func heading() {
        let text = "# Lisbon trip\nplain # not a heading\n####### seven\n#tag"
        #expect(covered(.heading, in: text) == ["# Lisbon trip"])
        #expect(covered(.marker, in: text) == ["#"])
        #expect(covered(.tag, in: text) == ["#tag"])
    }

    @Test("list markers and checkboxes are tinted", .spec("design-system/syntax-styling"))
    func markers() {
        let text = "- plain\n- [ ] open\n  * [x] done\n1. first\n2) second\n-not a list\n- [y] not a box"
        #expect(covered(.marker, in: text) == ["-", "-", "[ ]", "*", "[x]", "1.", "2)", "-"])
    }

    @Test("tags need a letter and a place to start")
    func tags() {
        let text = "pay #bills and #2026 and #a/b-c, not a#b or &#x27; or https://x.org/#top"
        #expect(covered(.tag, in: text) == ["#bills", "#a/b-c"])
    }

    @Test("bold, links and code", .spec("design-system/syntax-styling"))
    func inline() {
        let text =
            "a **flight** and __stay__, [the hotel](https://example.com), [[Lisbon trip]], https://apple.com, `rm -rf`"
        #expect(covered(.bold, in: text) == ["**flight**", "__stay__"])
        #expect(
            covered(.link, in: text) == ["[the hotel](https://example.com)", "[[Lisbon trip]]", "https://apple.com"])
        #expect(covered(.code, in: text) == ["`rm -rf`"])
    }

    @Test("a fenced block is all code, and nothing in it is styled otherwise")
    func fence() {
        let text = "```\n# not a heading\n- not a list\n```\n# heading"
        #expect(covered(.code, in: text) == ["```", "# not a heading", "- not a list", "```"])
        #expect(covered(.heading, in: text) == ["# heading"])
        #expect(covered(.marker, in: text) == ["#"])
    }

    @Test("ranges count characters, so emoji and accents don't shift them")
    func characterOffsets() {
        let text = "👨‍👩‍👧 café **bold** ✅"
        #expect(covered(.bold, in: text) == ["**bold**"])
    }

    @Test("only weight and color change, from the design tokens, and the rest of the text is left alone")
    func attributes() throws {
        let text = "# Title\n- [ ] task #tag\n**b** `c` [l](u)\nplain"
        let styled = MarkdownSyntaxStyler.styled(text)
        #expect(String(styled.characters) == text)
        func attributes(of piece: String) throws -> (font: Font?, color: Color?) {
            let range = try #require(styled.range(of: piece))
            return (styled[range].font, styled[range].foregroundColor)
        }
        let bold = MarkdownSyntaxStyler.boldFont
        #expect(try attributes(of: "Title").font == bold)
        #expect(try attributes(of: "**b**").font == bold)
        #expect(try attributes(of: "#tag").color == IBColor.brandTint)
        #expect(try attributes(of: "[ ]").color == IBColor.brandTint)
        #expect(try attributes(of: "[l](u)").color == IBColor.brandTint)
        #expect(try attributes(of: "`c`").color == Color.secondary)
        let plain = try attributes(of: "plain")
        #expect(plain.font == nil && plain.color == nil, "Plain text keeps the editor's own font and color")
        // Weight and color only: no run has anything else, such as a size or an underline.
        for run in styled.runs {
            #expect(
                run.underlineStyle == nil && run.strikethroughStyle == nil && run.link == nil
                    && run.backgroundColor == nil)
        }
    }

    @Test(
        "pasted fonts and colors are dropped, and styling twice changes nothing", .spec("design-system/syntax-styling"))
    func dropsPastedStyles() throws {
        var pasted = AttributedString("Hello world")
        pasted.font = .system(size: 40, design: .serif)
        pasted.foregroundColor = .red
        MarkdownSyntaxStyler.style(&pasted)
        #expect(pasted.runs.allSatisfy { $0.font == nil && $0.foregroundColor == nil })

        let once = MarkdownSyntaxStyler.styled("# A **b** #c")
        var twice = once
        MarkdownSyntaxStyler.style(&twice)
        #expect(once == twice)
    }
}
