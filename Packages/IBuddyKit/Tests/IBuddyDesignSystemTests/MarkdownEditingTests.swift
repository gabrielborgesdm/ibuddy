import Foundation
import MarkdownUI
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

@Suite("Markdown editing and changes")
struct MarkdownEditingTests {
    private func apply(
        _ format: MarkdownFormat, to text: String, select: String? = nil
    ) -> (text: String, selection: String) {
        let ns = text as NSString
        let range = select.map { ns.range(of: $0) } ?? NSRange(location: ns.length, length: 0)
        let edit = MarkdownFormatting.edit(format, in: text, selection: range)
        let result = ns.replacingCharacters(in: edit.range, with: edit.replacement)
        return (result, (result as NSString).substring(with: edit.selection))
    }

    @Test("the checkbox turns the selected line into a task", .spec("design-system/formatting-from-the-toolbar"))
    func checkbox() {
        #expect(apply(.checkbox, to: "Renew passport\n", select: "Renew passport").text == "- [ ] Renew passport\n")
        #expect(
            apply(.checkbox, to: "- [ ] Renew passport", select: "Renew").text == "Renew passport",
            "A second tap removes it")
    }

    @Test(
        "Formatted shows the line the checkbox made as a task with an empty box",
        .spec("design-system/formatting-from-the-toolbar"))
    func formattedTask() {
        let line = apply(.checkbox, to: "Renew passport\n", select: "Renew passport").text
        let shown = MarkdownSyntax.formatted(line)

        // The Markdown parser reads it as a task list item that isn't done: an unchecked input, not a checked one.
        let html = MarkdownContent(MarkdownPreparation.prepare(shown, isStreaming: false)).renderHTML()
        #expect(html.contains("<input type=\"checkbox\" disabled=\"\"") && !html.contains("checked=\"\""), "\(html)")
        #expect(html.contains("Renew passport"))
        // And the theme draws a task that isn't done as an empty box.
        #expect(IBTaskMarker.symbol(isCompleted: false) == "square")
        #expect(IBTaskMarker.symbol(isCompleted: true) == "checkmark.square.fill")
    }

    @Test("bold wraps the selection and a second tap unwraps it")
    func bold() {
        let wrapped = apply(.bold, to: "a flight today", select: "flight")
        #expect(wrapped.text == "a **flight** today")
        #expect(apply(.bold, to: wrapped.text, select: "**flight**").text == "a flight today")
        #expect(apply(.bold, to: "x", select: nil).text == "x****", "With no selection the markers wait for the text")
    }

    @Test("a link keeps the selection as its text and selects the address to type")
    func link() {
        let result = apply(.link, to: "see the hotel", select: "the hotel")
        #expect(result.text == "see [the hotel](url)")
        #expect(result.selection == "url")
    }

    @Test("the heading button cycles through levels and back to plain")
    func heading() {
        var text = "Plan"
        var seen: [String] = []
        for _ in 0..<7 {
            text = apply(.heading, to: text, select: nil).text
            seen.append(text)
        }
        #expect(seen == ["# Plan", "## Plan", "### Plan", "Plan", "# Plan", "## Plan", "### Plan"])
    }

    @Test("the list button prefixes each selected line, once")
    func list() {
        #expect(apply(.list, to: "a\nb", select: "a\nb").text == "- a\n- b")
        #expect(apply(.list, to: "- a\n- b", select: "- a\n- b").text == "a\nb")
    }

    @Test("an Obsidian embed shows as an image in the formatted view")
    func formatted() {
        #expect(MarkdownSyntax.formatted("![[Passport photo.png]]") == "![Passport photo.png](Passport%20photo.png)")
        #expect(MarkdownSyntax.formatted("plain **text**") == "plain **text**")
    }

    @Test("primary text keeps 4.5:1 on both tints, light and dark")
    func tintsAreReadable() {
        for kind in [DiffPalette.Kind.added, .removed] {
            for dark in [false, true] {
                let tint = DiffPalette.rgb(kind, dark: dark)
                let text = DiffPalette.contrast(of: tint, withWhiteText: dark)
                #expect(text >= 4.5, "\(kind) dark=\(dark): \(text)")
            }
        }
    }

    @Test(
        "what can't be seen in a changed line is shown, and what is read says what changed",
        .spec("design-system/change-preview-with-voiceover"),
        .spec("design-system/hidden-characters-in-a-read-only-block"))
    func linesAreHonest() {
        #expect(ChangesView.visible("a\u{202E}b") == "a⟨U+202E⟩b")
        #expect(IBVisibleText.escaping("x\u{200B}y\u{2066}z\u{0007}") == "x⟨U+200B⟩y⟨U+2066⟩z⟨U+0007⟩")
        #expect(IBVisibleText.escaping("a\nb\u{202E}") == "a⟨U+000A⟩b⟨U+202E⟩", "One line has no line breaks")
        #expect(IBVisibleText.escaping("a\nb\u{202E}", keepingLineBreaks: true) == "a\nb⟨U+202E⟩")
        #expect(IBVisibleText.escaping("👨‍👩‍👧 \tok") == "👨‍👩‍👧 \tok", "Joiners inside an emoji stay")
        // The scenario's lines, in the order VoiceOver reads them, said in full.
        #expect(ChangesView.spoken(ChangesLine(.removed, "- [ ] Unimed - 14")) == "Removed: - [ ] Unimed - 14")
        #expect(ChangesView.spoken(ChangesLine(.added, "- [x] Unimed - 14")) == "Added: - [x] Unimed - 14")
        #expect(ChangesView.spoken(ChangesLine(.added, "")) == "Added: blank line")
        #expect(ChangesView.spoken(ChangesLine(.context, "x")) == "x")
        #expect(ChangesView.symbol(.added) == "+" && ChangesView.symbol(.removed) == "\u{2212}")
    }
}
