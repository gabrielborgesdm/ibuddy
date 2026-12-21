# design-system Specification

## Purpose

Gives every screen and every plugin card one native, accessible look and feel. It follows Apple's Human Interface Guidelines and Liquid Glass, with a quality bar every UI must meet.

## Requirements

### Requirement: UI adapts to Dynamic Type without losing content
All screens and cards SHALL use Dynamic Type text styles. At every text size, including the largest accessibility size, no text SHALL be clipped or truncated in a way that hides information.

#### Scenario: Largest accessibility text size
- **WHEN** the system text size is the largest accessibility size
- **THEN** chat messages, the composer, confirmation cards and the reminders card show all their information without clipping

#### Scenario: New chat pieces at the largest text size
- **WHEN** the system text size is the largest accessibility size
- **THEN** attachment chips, composer notices, the answer's actions, code blocks, tables, the tool status and the model picker's menu rows show all their information without clipping, with long file and model names wrapping instead of being cut
- **AND** when the conversation's title truncates a long model name, its VoiceOver label still carries the full name

#### Scenario: Many attachments at the largest text size
- **WHEN** the system text size is the largest accessibility size, the keyboard is up, and the draft has ten attachments and a notice
- **THEN** the attachment list scrolls within a limited height, and the text field and the send control stay on screen

### Requirement: UI supports light and dark appearance
All screens and cards SHALL be legible and correct in both light and dark appearance, using system semantic colors.

#### Scenario: Dark appearance
- **WHEN** the system appearance is dark
- **THEN** all screens and cards render with dark-appropriate colors and sufficient contrast

### Requirement: UI is fully usable with VoiceOver
Every interactive element SHALL have an accessibility label. Chat messages SHALL be read in conversation order, each with its author (you or IBuddy). Streaming updates SHALL NOT interrupt VoiceOver repeatedly.

#### Scenario: Send a message with VoiceOver
- **WHEN** VoiceOver is on and the user navigates the chat screen
- **THEN** the user can reach the text field and the send control, both labelled, and send a message

#### Scenario: Accessibility audit passes
- **WHEN** the system accessibility audit runs on the chat and Settings screens
- **THEN** it reports no issues

#### Scenario: Attach and choose a model with VoiceOver
- **WHEN** VoiceOver is on
- **THEN** the user can open the add menu, attach a file, hear each attachment's name and type, remove it, and open the model picker and hear which model is selected

#### Scenario: Message with attachments read in order
- **WHEN** VoiceOver reads a sent message with an image and a PDF
- **THEN** it reads the author, then each attachment's kind and name, then the text

#### Scenario: Answer read with its model
- **WHEN** VoiceOver reads a finished answer
- **THEN** it reads the author, the answer's text, then the model that answered and the Copy and Share actions

#### Scenario: Composer notice with VoiceOver
- **WHEN** VoiceOver is on and the composer shows that the model can't take the attached images
- **THEN** the notice is announced once, its action and its dismiss control can be reached, each with a touch target of at least 44 points, and the send control's hint says why sending will stop or is unavailable

#### Scenario: Title menu rows with VoiceOver
- **WHEN** VoiceOver is on, an image is attached, and the user opens the title menu
- **THEN** each row is read as the model's name, its mark (such as "Up to 3 images", "Can't see images" or "No longer offered"), and whether it is selected, each once

### Requirement: Motion and transparency preferences are respected
When Reduce Motion is on, animations SHALL be replaced with non-motion transitions. When Reduce Transparency is on, translucent (glass) surfaces SHALL become opaque.

#### Scenario: Reduce Transparency
- **WHEN** Reduce Transparency is on
- **THEN** the composer renders on an opaque background

#### Scenario: Jump button with Reduce Transparency
- **WHEN** Reduce Transparency is on and the jump-to-latest button is shown
- **THEN** the button renders on an opaque background

#### Scenario: Reduce Motion
- **WHEN** Reduce Motion is on and an answer streams in
- **THEN** no sliding or scaling animations are used

#### Scenario: Thinking indicator with Reduce Motion
- **WHEN** Reduce Motion is on and IBuddy is thinking before the first words of an answer
- **THEN** the thinking indicator and the streaming marker are shown without pulsing

#### Scenario: Jump to latest with Reduce Motion
- **WHEN** Reduce Motion is on and the user taps the jump-to-latest button
- **THEN** the conversation moves to the latest message without a scrolling animation

### Requirement: Plugin cards share the app's visual language
Cards rendered by plugins SHALL use the shared components and tokens, so they match the app's spacing, typography, colors and corner radii. In a card whose rows are their own accessibility elements, such as the calendar card, the card's title and any section headings inside it SHALL be headings for VoiceOver. The Reminders card, which is one button, is out of scope.

#### Scenario: Reminders card uses shared components
- **WHEN** the reminders card is shown
- **THEN** it uses the shared card, row and typography components, and matches the app in light and dark appearance at all text sizes

#### Scenario: Calendar card uses shared components
- **WHEN** the calendar card is shown, for one day, for several days, with more than ten events, and for an added event
- **THEN** it uses the shared card, section header, row and typography components, and matches the app in light and dark appearance at all text sizes

#### Scenario: Card titles are headings
- **WHEN** a VoiceOver user moves by headings through a conversation that has a calendar card covering several days
- **THEN** VoiceOver stops on the card's title and on each day heading

### Requirement: Sources, their status and note blocks use shared components
Citations of notes, files and web pages SHALL use one shared source item that knows its kind; web items SHALL behave as today. A source's status in Settings SHALL use one shared row; note blocks in cards SHALL use the shared card and markdown components. Each SHALL be readable in full at every text size and in both appearances, and read by VoiceOver with its kind, title and location.

#### Scenario: Note row in Sources
- **WHEN** the Sources list shows the note "Lisbon trip" cited at "Return flight"
- **THEN** its row shows "Lisbon trip" with "Return flight" below it, has the button trait and no outward arrow, and opens the note's preview

#### Scenario: Source status at the largest text size
- **WHEN** Sources shows a vault that is indexing, at the largest accessibility text size, with an 80-character vault name
- **THEN** the name, "Indexing 40 of 338 files" and the progress are shown in full, and VoiceOver reads the row as one element with the progress value

#### Scenario: Indexing progress isn't announced
- **WHEN** indexing advances while VoiceOver is on and focus is elsewhere
- **THEN** nothing is announced; focusing the row reads "Personal, Indexing 40 of 338 files"

#### Scenario: Wide table and long code in a card
- **WHEN** a card shows a 40-column table and a 500-line code block
- **THEN** the table scrolls sideways, the code shows 40 lines then "Show whole code block", and neither is clipped at the largest text size

#### Scenario: Task list in a card
- **WHEN** a checklist card shows one done and one open task, with the vault connected
- **THEN** VoiceOver reads them as "Rent, toggle, done" and "Insurance, toggle, not done", the whole row is the tap target at least 44 pt tall, and tapping plays a selection haptic

#### Scenario: Task being written
- **WHEN** the user taps a task and the write is running
- **THEN** a small spinner takes the box's exact place with no layout shift, the spinner grows with the text size, VoiceOver says "saving" in place of "done" or "not done", further taps are ignored until it finishes, and with Reduce Motion the box changes with no effect

#### Scenario: Read-only checklist
- **WHEN** a checklist card shows in a conversation whose vault is disconnected
- **THEN** its rows have no toggle trait and VoiceOver reads only their text and state

### Requirement: Confirmations show changes and edit Markdown
A confirmation SHALL be able to show a before/after preview of lines, marked with "−" and "+" and a tint, never by color alone, and a Markdown editor with light syntax styling, a formatting toolbar and a Markdown / Formatted switch. Both SHALL work at every text size, in both appearances and with VoiceOver.

#### Scenario: Change preview with VoiceOver
- **WHEN** a confirmation's preview removes "- [ ] Unimed - 14" and adds "- [x] Unimed - 14"
- **THEN** VoiceOver reads "Removed: - [ ] Unimed - 14" then "Added: - [x] Unimed - 14", and in grayscale the two lines are still told apart by "−", "+" and the strikethrough

#### Scenario: Formatting from the toolbar
- **WHEN** the user selects "Renew passport" in the Markdown editor and taps Checkbox
- **THEN** the line becomes "- [ ] Renew passport", and Formatted shows it as an empty checkbox

#### Scenario: Long text at the largest size
- **WHEN** the editor holds 200 lines at the largest accessibility text size
- **THEN** the editor fills the screen pushed from the confirmation, the text scrolls inside it, its only button in the navigation bar is Done (no second Cancel and no action), and nothing is clipped; Done returns to the review page, which shows the recomputed Changes, and the user approves only there

#### Scenario: Syntax styling
- **WHEN** the editor shows "# Title", "- [ ] task #tag", "**bold**", "`code`" and "[a link](https://example.com)"
- **THEN** the heading and the bold text are bold, the list marker, the checkbox, the tag and the link are tinted, the code is in the secondary color, nothing changes size, and pasted rich text arrives as plain Markdown without its own fonts or colors

#### Scenario: Hidden characters in a read-only block
- **WHEN** a confirmation shows read-only text, or a Changes line, that contains U+202E or a zero-width space
- **THEN** each is shown as "⟨U+202E⟩" or "⟨U+200B⟩", while the editor keeps the raw text

#### Scenario: Undo across the switch
- **WHEN** the user types, switches to Formatted and back, and taps Undo
- **THEN** the typing is undone and the cursor is at the first character that changed

#### Scenario: Changes block in light mode
- **WHEN** a Changes block shows in light mode, and again with Increase Contrast on
- **THEN** its fill is the surface color and stands out from the grouped background in both

#### Scenario: Cancel after editing
- **WHEN** the user has edited the text and taps Cancel
- **THEN** a dialog attached to Cancel says "Nothing will be added to Senhas." and offers "Discard Changes" (destructive) and "Keep Editing", and nothing is written unless they go back and approve

#### Scenario: Formatted view doesn't open links
- **WHEN** the text has "[pay](shortcuts://run)" and an embedded remote image, and the user switches to Formatted
- **THEN** "pay" shows as styled text that opens nothing, and the image shows as a placeholder with its name
