# Design

## Approach: native first

The standard for iOS UI is **SwiftUI following Apple's [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)**. When the app is built with the iOS 27 SDK, system controls (navigation bars, tab bars, sheets, toolbars, buttons) get **Liquid Glass** automatically.

**We don't use third-party UI kits.** They look off-platform and fall behind every iOS release. We polish with first-party APIs, and we keep a small in-house design system for the parts Apple doesn't provide: chat bubbles, the composer and result cards.

## `IBuddyDesignSystem`

### Tokens

| Token | Rule |
|---|---|
| Spacing | `Spacing.xs/s/m/l/xl` (4/8/12/16/24 pt). No literal paddings in feature code |
| Radii | `Radius.card`, `Radius.bubble`, `Radius.chip` |
| Color | System semantic colors (`.primary`, `.secondary`, `.background`…) plus **one** brand tint. No literal colors |
| Typography | **Dynamic Type text styles only** (`.body`, `.callout`, `.headline`…). No fixed point sizes |
| Motion | `Motion.standard/quick/emphasized`, which fall back to no motion when Reduce Motion is on. Use `ibAnimation(_:value:)` |
| Surfaces | `ibSurface(in:)` draws Liquid Glass, or an opaque fill when Reduce Transparency is on |

### Components

`UserMessage`, `AnswerLayout`, `StreamingText`, `MarkdownText`, `Composer` (**+** menu, attachment tray, stop/send morph), `IBCard` (its title is a VoiceOver heading), `IBCardSectionHeader` (a heading inside a card that groups rows, such as a day), `IBListRow`, `ConfirmationCard` (a destructive confirmation has a red "Delete" button and a trash symbol, and never offers "Always allow"; removing text from a note is a red "Remove" (`ConfirmationAction.remove`), which deletes no item; `ConfirmationSheet` scrolls it so both buttons stay reachable at the largest text size), `ChangesView` (a before/after preview: lines wrap, a leading "−"/"+" column, removed lines struck through, an opaque fill, tints `IBColor.diffAdded(_:)` / `diffRemoved(_:)` at 4.5:1 or more with primary text, control characters shown as `⟨U+XXXX⟩` by the shared `IBVisibleText`, which the read-only text of a confirmation uses too; the fill is `IBColor.surface(_:)`, stronger with Increase Contrast; VoiceOver reads "Added: …", "Removed: …"), `MarkdownEditor` (a generic Markdown source editor: a monospaced `TextEditor` over an `AttributedString` with light syntax styling from `MarkdownSyntaxStyler`, which changes only weight and color — headings and `**bold**` bold, list and checkbox markers, `#tags` and links tinted, code secondary — and drops pasted styles; autocorrect, smart quotes and smart dashes off; a keyboard toolbar for heading, bold, italic, list, checkbox, link, undo, redo with 44-pt targets and Done pinned after it; a Markdown/Formatted switch; undo history and selection live in `MarkdownEditorModel`, above the switch; push it as a full page, never inside a scrolling form, with its own Done that returns to the review page; it uses SwiftUI only), `EmptyState`, `SourceRow`, `CitationChip`. `MessageBubble` stays for plain bubbles. `ProviderBadge` arrives with the milestone that needs it (M5).

**The answer layout.** The conversation reads like ChatGPT's. The user's message is a bubble on the trailing side (`UserMessage`), with its attachments above it. An answer is full width with no bubble (`AnswerLayout`). Under it sits one 44-pt slot: while the answer streams it holds a `StreamingMarker` (a pulsing dot), and when the turn ends the same slot holds `AnswerActions` (the model that wrote the answer, Copy and Share), so the text above never moves. Before the first words, a `ThinkingIndicator` shows. While a tool runs, a `ToolStatusLine` ("Checking Reminders…") replaces it. The dots are 10 pt (scaled), hidden from VoiceOver, and still with Reduce Motion; the conversation announces each step once instead. A long-press on a message offers Copy and Select Text, and on an answer Copy, Share and Select Text. Copy and Share wait for the turn to end. **Select Text** opens a sheet with the message's own text as plain text, in a read-only text view where any part can be selected, with Done to close it. It follows Dynamic Type and scrolls when the text is long. The design system only offers the menu item (`onSelectText`); the sheet is a UIKit text view, so it lives in IBuddyUI and the conversation presents it. `CopyFeedbackButton` is the one Copy button: it shows a checkmark and "Copied" for 1.5 s, plays the success haptic and posts an announcement. The clipboard itself is a closure the screen supplies (`ibCopyText` for code blocks), so the design system doesn't touch it. The conversation opens at its latest message and follows a growing answer only while the user is at the bottom; scrolled away, it stays put and shows `JumpToLatestButton`, which jumps without animation under Reduce Motion.

**Sources.** When an answer cites web pages, `AnswerActions` adds Sources before Copy, so Copy and Share keep their place at the trailing edge. The row shows labeled buttons. When they don't fit, Sources shows only its icon first, then the model label wraps, so Copy and Share keep their labels and their place; only if that doesn't fit either do all three show icons only (labels kept for VoiceOver and Voice Control). The row becomes a column at accessibility sizes. Sources' `accessibilityValue` is the count, and it is also in the answer's long-press menu. It opens a sheet (IBuddyUI) with a standard `List` of `SourceRow`s, medium and large detents, an opaque grouped background (so the conversation doesn't show through), and a close button. A `SourceItem` is plain values (title, host, url): the host always comes from the URL, without `www.`, never from the title, which is untrusted; an empty title shows the host, with the path under it. `SourceRow` is a button with the link trait, the title then the host, a trailing `arrow.up.right` hidden from VoiceOver, and Copy Link and Share on long-press. Titles and sites have no line limit, so they are always shown in full. Nothing is fetched to show sources, and a tap opens the page with `openURL`, so in the default browser.

**Citation chips.** A citation in an answer, `([apple.com](https://…))` right after the cited text, becomes a `CitationChip`: a capsule with the site's name in caption semibold, primary text on a 12% `IBColor.brandTint` fill (the tint as text on that fill is under 4.5:1), at least 44 pt tall, labeled "Source: apple.com" for VoiceOver. MarkdownUI can't place views inside text, so the paragraph style (`IBMarkdownTheme`) takes a paragraph's citations out of its text (`Citations.extract`) and puts its chips in a wrapping row (`ChipFlow`) under it. That covers list items and quotes too; a citation in a table cell stays a plain link. While an answer streams, a citation that hasn't finished arriving is hidden, so no bracket or half an address flashes. While ChatGPT searches, `ToolStatusLine` shows "Searching the web…", in place of the streaming marker when it comes after the first words.

**Notes and files.** A `SourceItem` also has a `kind` (web, note or file), a `sourceID` for the note kinds and a location label (the cited section or page); web items are unchanged, and the Sources sheet lists Notes above Web. A note citation in an answer is a `NoteCitationChip` (the note's title, a note symbol, at least 44 pt tall, labeled "Note: <title>" for VoiceOver) and opens the preview sheet; the chip exists only for an id that `IBSourceLedger` holds, so a link the model made up renders as plain text. `NoteBlockCard` draws what a note tool returned: Markdown blocks, a table (`NoteTableView`, at most 20 rows with "Show whole table"), a code block (`NoteCodeView`, at most 40 lines with "Show whole code block") and read-only task rows (`NoteTaskList`), all scrolling sideways instead of wrapping. `VaultImageStrip` shows up to six thumbnails then "Show all N", opens one in a full-screen viewer with Share, labels each "<file>, in <note>" for VoiceOver, and says "Sent to ChatGPT (OpenAI)" when the pictures went to a cloud model. `NoteBlocksView(isCapped: false)` is the same blocks in full, for the preview sheet (IBuddyUI `NotePreviewSheet`: medium and large detents, scrolled to the cited heading with VoiceOver focus there, a PDF at its page, Quick Look for other files, and "This note is no longer available" and "Can't open <folder>" states). `SourceStatusRow` (a title, a state line and an optional action, one accessibility element) is the row of Settings › Sources; `SourcesCopy` holds the copy of every state, and each state has a `#Preview`. A problem is shown by an `IBColor.warning` symbol only: the text stays in the primary color.

**Checklists.** `ChecklistCard` draws a note's tasks as a list you can tick in the conversation: the note's title above, a heading per list, and one row per task with a box (`checkmark.square.fill` or `square`), the task as Markdown (links removed: a tap ticks, never opens anything) and, under it, what went wrong. Each row is one `Button` whose action ignores taps while a write runs, the task is gone or the card is read-only. It is at least 44 pt tall, and VoiceOver reads it as a toggle without the button trait: label the task, value "done" or "not done" followed by the row's message ("Rent, toggle, done"). While a write runs a `ProgressView` takes the box's exact frame, so nothing moves, and under Reduce Motion the symbol changes with no effect. Success plays `.sensoryFeedback(.selection)`, failure `.error`, and a row message is announced once. Until its owner has looked at the note (`isLoading`) the rows can't be tapped and the footer's room is kept, so the card doesn't change height. A read-only card says why in a footer ("Connect Personal in Sources to change this list"). The model's own `- [ ]` and `- [x]` in an answer are drawn by `IBMarkdownTheme`'s `taskListMarker` in the secondary color and read "<text>, done" or "<text>, not done", so they aren't taken for the card's toggles.

**Markdown theme.** `IBMarkdownTheme` (MarkdownUI's `Theme`) sets a heading scale, `Spacing`-based paragraph and list spacing, inline code on a soft fill, block quotes with a leading bar, tables that scroll sideways, and code blocks (`IBCodeBlock`) with a language label, a Copy button, a monospaced font and sideways scrolling instead of wrapping. There is no syntax highlighting: it would need a dependency and an ADR.

**Attachments.** An attachment is an `AttachmentItem` (plain values: name, kind, type label, size, thumbnail, state). `AttachmentThumbnail` and `FileChip` draw it, each as one accessibility element with a named Remove action and a 44-pt remove target. States: ready, preparing (progress), failed, "No text found", and "No longer available" (a sent attachment whose copy is gone: no button trait, read as "<name>, no longer available"; on a thumbnail the label stops growing at the large size, like the thumbnail, and a long press shows it in the Large Content Viewer). At ten attachments the **+** menu's rows are dimmed. `AttachmentTray` sits above the field: one row that scrolls sideways at every text size, with the destination note ("Sent to ChatGPT (OpenAI)") under it. `SentAttachments` shows the same items above a sent message. Thumbnails grow with the text size up to 80 points, then stop: a photo has no text to read. At accessibility sizes every file chip is 300 points wide, so above a sent message a long name wraps instead of running off in one line. In the tray the chip has its × on the corner, as on a thumbnail, and shows the size alone, or its state on up to two lines ("Couldn't be read" is never cut off), so ten attachments, a notice and the keyboard leave the field and Send on screen. **Exception to "nothing truncated":** the name in that chip keeps to one line, shortened in the middle. VoiceOver reads it whole, and a long press shows it whole in the Large Content Viewer. Items in the tray are 16 points apart, so a remove target never reaches into the next item. The row flashes its scroll indicator and scrolls to a newly added attachment.

Dictation adds five more, all driven by one `ComposerDictation` value that holds plain text and closures, so the design system never imports a speech framework:

- `Composer` with a `ComposerDictation` shows a mic just before send. Without one it looks and behaves as before. While listening, and at accessibility text sizes, the words or the field take the first row and the controls a second one.
- `DictationTranscript` takes the field's place while listening. Settled words are primary and words that may still change are secondary. It grows to six lines and then scrolls with the newest words in view. New words replace the old without animation, so nothing shows twice while the recognizer corrects itself. VoiceOver reads only the settled words.
- `DictationLevelMeter`: seven bars that follow the voice, or a still `waveform` symbol with Reduce Motion on.
- `LanguageChip`: a globe, the language's name and a chevron, dropping to a short code when space is tight. Its label always has the full name.
- `ComposerNotice`: one message above the field with an optional action and a dismiss control, each with a 44-pt target. Its content is a `ComposerNoticeContent` (message, symbol, action title, priority), which dictation and attachments both make. One shows at a time, by priority: a dictation error that stopped listening, then an event that just happened (a limit reached, an unsupported file), then a note about the draft as it stands (a model that can't see the images), then a dictation hint. The announcement for VoiceOver is posted once, after any picker or sheet has finished going away. The action wraps onto more lines at large text sizes rather than being cut off.

A `ComposerAttachments` value (plain values and closures, like `ComposerDictation`) gives the composer its **+** menu (Photos, Camera, Files, Paste Image: the screen supplies the rows), the draft's tray and notice, and why Send is disabled. **+** leads the field row, or the controls row when dictation uses two rows, and is disabled while listening. Send is disabled while an attachment is preparing or failed, or when the caller says why, and its VoiceOver hint names the reason.

Snapshots of these use the opaque surface: over glass, dimmed text and the chip's fill are drawn with vibrancy, which snapshots don't capture.

The conversation's title is the model menu (IBuddyUI `ModelPickerMenu`, through `toolbarTitleMenu`). The system draws the menu, so SwiftUI accessibility modifiers on its rows never reach it: each row is a `Toggle` whose title is the model's name and whose second text is its mark ("Can't see images", "Up to 3 images", "No longer offered"). The system shows that as a subtitle with a checkmark, and VoiceOver reads the name, the mark and "selected", each once.

`ProviderStopCard` (IBuddyUI) shows why a turn ended without an answer from the chosen provider. It has the reason as a title and a sentence, then one or two buttons: the main action (for example "Answer on this iPhone" or "Sign in again") and, when there is a second way out, a plain one. Buttons use `ProviderStopCard.CardButton` so they keep a 44pt target and wrap at accessibility sizes. Once answered, or when a new message arrives, the buttons go away and the card turns into a one-line note. The ChatGPT settings section (`ChatGPTSettingsSection`) uses stock Form rows, with a text sign-in button because OpenAI provides no official asset.

Plugins **must** build their result cards from these components. The SDK re-exports the design system, so a plugin's card looks like the rest of the app.

### Liquid Glass

- Use `.glassEffect()` and `GlassEffectContainer` for the **composer**, and for the floating controls that sit next to it (the jump-to-latest button, drawn with `ibSurface(in: Circle())`, 44 pt, centered just above the composer without touching its glass). Other surfaces use standard materials.
- Respect **Reduce Transparency**: fall back to an opaque material.
- Don't stack glass on glass, and keep text on glass legible (check contrast in snapshots).

### Platform polish

- SF Symbols with `symbolEffect` animations.
- `sensoryFeedback` haptics for send, tool completion and confirmation.
- `matchedGeometryEffect` and `PhaseAnimator` for streaming and card reveals.
- System Writing Tools in the composer.

## Markdown output

Model output is markdown, and SwiftUI `Text` can't render block elements (lists, code blocks, tables). We use **MarkdownUI** (or its successor from the same author, once it's stable). It must handle **streaming** without flicker. There is no syntax highlighting in code blocks, which would need a dependency and an ADR. Remote images are never loaded. See [ADR 0006](decisions/0006-dependency-policy.md).

## The quality bar (required for every UI change)

- [ ] Light **and** dark mode
- [ ] The full Dynamic Type range, including accessibility sizes, with no clipped or truncated content
- [ ] VoiceOver: labels, traits and a sensible reading order. Custom actions for complex rows
- [ ] Reduce Motion and Reduce Transparency are respected
- [ ] **Snapshot tests** in light and dark mode, at the default and largest text sizes, for every component and plugin card
- [ ] `#Preview` exists, driven by `MockProvider` and fakes
- [ ] The XCUITest `performAccessibilityAudit()` passes on the affected screens

## Workflow

1. Mock the screen from Apple's official **iOS 27 Design Resources** (the Figma or Sketch UI kit).
2. Build it in previews using design-system components only.
3. Add snapshots, then run the accessibility audit.
4. New tokens or components go here **and** in the DocC catalog of `IBuddyDesignSystem`.
