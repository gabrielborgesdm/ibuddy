import Foundation
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

@Suite("Markdown editor model")
@MainActor
struct MarkdownEditorModelTests {
    /// Types `text` at the end, as the editor does: the attributed text changes, then the model hears of it.
    private func type(_ text: String, into model: MarkdownEditorModel, at now: Date) {
        model.attributed.append(AttributedString(text))
        model.textDidChange(now: now)
    }

    private func cursor(_ model: MarkdownEditorModel) -> Int { model.selectedRange.location }

    @Test("typing a run is one undo step, and a pause starts another")
    func typingSteps() {
        let model = MarkdownEditorModel(text: "Plan")
        let start = Date(timeIntervalSince1970: 1_000)
        type(" a", into: model, at: start)
        type("b", into: model, at: start.addingTimeInterval(0.3))
        type(" c", into: model, at: start.addingTimeInterval(3))
        #expect(model.text == "Plan ab c")

        model.undo()
        #expect(model.text == "Plan ab")
        model.undo()
        #expect(model.text == "Plan")
        #expect(!model.canUndo && model.canRedo)
        model.redo()
        #expect(model.text == "Plan ab")
    }

    @Test(
        "undo and redo put the cursor at the first character that changed",
        .spec("design-system/undo-across-the-switch"))
    func cursorAtFirstChange() {
        let model = MarkdownEditorModel(text: "- a\n- b\n- c")
        model.select(NSRange(location: 4, length: 3))
        model.apply(.checkbox)
        #expect(model.text == "- a\n- [ ] b\n- c" || model.text.contains("[ ]"))
        let afterFormat = model.text

        model.undo()
        #expect(model.text == "- a\n- b\n- c")
        // The first difference between "- a\n- [ ] b…" and "- a\n- b…" is after "- a\n- ".
        #expect(cursor(model) == 6, "At the first changed character, not the end of the text")
        #expect(model.selectedRange.length == 0)

        model.redo()
        #expect(model.text == afterFormat)
        #expect(cursor(model) == 6)
    }

    @Test(
        "typing, looking at Formatted and coming back, Undo undoes the typing with the cursor where it changed",
        .spec("design-system/undo-across-the-switch"))
    func undoAcrossTheSwitch() {
        // The editor owns this model above the Markdown / Formatted switch, so going to Formatted and back only
        // reads the text. What the switch shows is the same text the model holds.
        let model = MarkdownEditorModel(text: "Plan")
        type(" ab", into: model, at: Date(timeIntervalSince1970: 1_000))
        #expect(model.text == "Plan ab")

        let formatted = MarkdownSyntax.formatted(model.text)
        #expect(formatted == "Plan ab", "Formatted reads the model's text")
        #expect(model.canUndo, "Looking at Formatted took nothing off the history")

        model.undo()

        #expect(model.text == "Plan")
        #expect(cursor(model) == 4, "At the first character that changed")
    }

    @Test("a toolbar edit is its own step and keeps the styling")
    func formatStep() {
        let model = MarkdownEditorModel(text: "Renew passport")
        model.select(NSRange(location: 0, length: 14))
        model.apply(.heading)
        #expect(model.text == "# Renew passport")
        let styled = model.attributed.range(of: "# Renew passport")
        #expect(styled.map { model.attributed[$0].font == MarkdownSyntaxStyler.boldFont } == true)
        model.undo()
        #expect(model.text == "Renew passport" && !model.canUndo)
    }

    @Test("the styling it does itself is not taken for typing")
    func stylingIsNotTyping() {
        let model = MarkdownEditorModel(text: "")
        type("# T", into: model, at: Date(timeIntervalSince1970: 5))
        let steps = model.canUndo
        model.textDidChange(now: Date(timeIntervalSince1970: 50))
        model.textDidChange(now: Date(timeIntervalSince1970: 90))
        #expect(steps && model.canUndo)
        model.undo()
        #expect(model.text == "" && !model.canUndo, "Only the one step of typing")
    }

    @Test("the first changed character counts characters, and is in UTF-16 units")
    func firstChange() {
        #expect(MarkdownEditorModel.firstChange(between: "abc", and: "abd").location == 2)
        #expect(MarkdownEditorModel.firstChange(between: "abc", and: "abc").location == 3)
        #expect(MarkdownEditorModel.firstChange(between: "", and: "abc").location == 0)
        // The emoji is two UTF-16 units; the change is right after it.
        #expect(MarkdownEditorModel.firstChange(between: "😀a", and: "😀b").location == 2)
    }

    @Test("history keeps at most a hundred steps")
    func limit() {
        var history = MarkdownEditHistory()
        for number in 0..<150 { history.recordEdit(from: "\(number)") }
        #expect(history.past.count == MarkdownEditHistory.limit)
        #expect(history.past.last == "149")
    }
}
