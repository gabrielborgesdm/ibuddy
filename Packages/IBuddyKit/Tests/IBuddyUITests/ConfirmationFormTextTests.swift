import Foundation
import IBuddyCore
import Testing

@testable import IBuddyUI

/// What the review page of an editable confirmation shows of the text, and what the discard dialog says.
@Suite("Confirmation form text")
@MainActor
struct ConfirmationFormTextTests {
    private func model(text: String) -> ConfirmationFormModel {
        ConfirmationFormModel(
            form: ConfirmationForm(
                readOnly: [.init(label: "Note", value: "Senhas")],
                fields: [.init(key: "text", label: "Text to add", kind: .markdown, value: text, isRequired: true)]),
            changes: [])
    }

    @Test(
        "a create card whose text hides a right-to-left override shows it as ⟨U+202E⟩, and the editor keeps it",
        .spec("design-system/hidden-characters-in-a-read-only-block"))
    func hiddenCharactersAreShown() {
        let model = model(text: "- pay \u{202E}0021 at 9\u{200B}\nsecond line")

        #expect(ConfirmationFormSheet.shownText(model.value("text")) == "- pay ⟨U+202E⟩0021 at 9⟨U+200B⟩\nsecond line")
        #expect(model.value("text").contains("\u{202E}"), "The editor works on the raw text")
    }

    @Test(
        "the discard message says what won't happen, with the note when there is one",
        .spec("design-system/cancel-after-editing"))
    func discardMessage() {
        #expect(DiscardMessage.text(for: .add, subject: "Senhas") == "Nothing will be added to Senhas.")
        #expect(DiscardMessage.text(for: .add, subject: nil) == "Nothing will be added.")
        #expect(DiscardMessage.text(for: .change, subject: "Contas") == "Nothing will be changed in Contas.")
        #expect(DiscardMessage.text(for: .save, subject: "Lisbon trip") == "Nothing will be saved to Lisbon trip.")
        #expect(DiscardMessage.text(for: .create, subject: "test 123") == "Nothing will be created.")
        #expect(DiscardMessage.text(for: .send, subject: "me@x.com") == "Nothing will be sent.")
        #expect(DiscardMessage.text(for: .remove, subject: "") == "Nothing will be removed.")
    }

    @Test(
        "Cancel declines at once until something is edited, then asks, and the dialog names its two buttons",
        .spec("design-system/cancel-after-editing"))
    func cancelAsksOnlyAfterEditing() {
        let model = model(text: "- pay rent")
        #expect(!model.hasEdits)
        #expect(CancelTap.of(hasEdits: model.hasEdits) == .declines, "No dialog before an edit")
        #expect(model.interactiveDismissIsDisabled == false, "A swipe still declines without edits")

        model.set("text", "- pay rent\n- call Ana")

        #expect(model.hasEdits)
        #expect(CancelTap.of(hasEdits: model.hasEdits) == .asksToDiscard, "The dialog opens after an edit")
        #expect(model.interactiveDismissIsDisabled, "A swipe can't throw the edit away")
        #expect(CancelTap.discard == "Discard Changes" && CancelTap.keepEditing == "Keep Editing")
        #expect(CancelTap.title == "Discard your changes?")
        #expect(DiscardMessage.text(for: .add, subject: "Senhas") == "Nothing will be added to Senhas.")

        // Editing the text back to what it was is no edit.
        model.set("text", "- pay rent")
        #expect(CancelTap.of(hasEdits: model.hasEdits) == .declines)
    }

    @Test("a removal asks as Remove, and a destructive request keeps its red button")
    func removeButtons() {
        func request(_ action: ConfirmationAction, destructive: Bool) -> ConfirmationRequest {
            ConfirmationRequest(
                toolID: ToolID(pluginID: "p", toolName: "t"), summary: "s", allowsAlwaysAllow: false,
                isDestructive: destructive, action: action)
        }
        #expect(ConfirmationSheetContent.buttons(for: request(.remove, destructive: true)) == .remove)
        #expect(ConfirmationSheetContent.buttons(for: request(.remove, destructive: true)).approve == "Remove")
        #expect(ConfirmationSheetContent.buttons(for: request(.remove, destructive: true)).isDestructive)
        #expect(ConfirmationSheetContent.buttons(for: request(.allow, destructive: true)) == .delete)
    }
}
