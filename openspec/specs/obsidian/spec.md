# obsidian Specification

## Purpose

Lets IBuddy find, read and show the user's Obsidian vault on the device (its notes, PDFs, Office files and images), through the platform retrieval service, without changing the vault.

## Requirements

### Requirement: The user connects a vault by choosing its folder
Settings › Sources SHALL offer "Choose Vault Folder…", which opens the system folder picker and keeps access to the chosen folder across launches. A folder without Obsidian's settings folder SHALL be refused with a way to choose again. When access is lost, IBuddy SHALL say it can't open the vault and offer to choose it again.

#### Scenario: Nothing connected
- **WHEN** the user opens Sources with no vault connected
- **THEN** it shows "Choose Vault Folder…" with the hint "Vaults are usually in iCloud Drive › Obsidian or On My iPhone › Obsidian"

#### Scenario: Vault connected
- **WHEN** the user chooses their vault folder in iCloud Drive › Obsidian
- **THEN** Sources lists the vault by its name and starts indexing it

#### Scenario: Not a vault
- **WHEN** the user chooses a folder that has no `.obsidian` folder and holds no vault
- **THEN** IBuddy says "This folder isn't an Obsidian vault" and offers Choose Again, and nothing is indexed

#### Scenario: Choosing the folder that holds the vaults
- **WHEN** the user chooses iCloud Drive › Obsidian, which holds the one vault *Personal*
- **THEN** Sources lists *Personal* and starts indexing it

#### Scenario: Folder with several vaults
- **WHEN** the user chooses a folder that holds the vaults Personal and Work
- **THEN** Sources says "This folder holds several vaults. Choose one:" with a button for each, and tapping Work connects Work without opening the picker again

#### Scenario: Folder that can't be opened
- **WHEN** IBuddy can't open the folder the user chose
- **THEN** it says "IBuddy can't open this folder" with Choose Again, never "This folder isn't an Obsidian vault"

#### Scenario: Access lost
- **WHEN** IBuddy can no longer open the vault's folder
- **THEN** its row says "Can't open *Personal*" with Choose Again, and searching it returns nothing until access is back

#### Scenario: Asking about notes with no vault connected
- **WHEN** no vault is connected and the user asks "what's in my Obsidian notes about Lisbon?"
- **THEN** the answer says "No Obsidian vault is connected" and offers an "Open Sources" button

### Requirement: The model can search the vault
The plugin SHALL offer a read tool that searches the vault for passages or whole notes, optionally limited to a folder, a tag, a date range or a kind of block (such as tasks or tables). It SHALL cover notes, the PDFs and Office files in the vault, and images through their file name, the note that shows them and the text read from them. Its results SHALL be marked untrusted.

#### Scenario: Answer from a note
- **WHEN** the user asks "when am I traveling back from Lisbon?" and the note "Lisbon trip" says the return flight is on 14 March
- **THEN** the answer contains 14 March and ends with a chip titled "Lisbon trip"

#### Scenario: Finding a note by what it's about
- **WHEN** the user asks "find that note about the apartment lease" and the note about it is titled "Rent 2026"
- **THEN** the answer names "Rent 2026" and cites it

#### Scenario: Answer from a PDF in the vault
- **WHEN** the user asks what "Report.pdf" in the vault says about a topic covered on its page 4
- **THEN** the answer uses the PDF's text, ends with a chip titled "Report.pdf", and Sources shows "Report.pdf" with "p. 4" below it

### Requirement: The model can read a note or part of it
The plugin SHALL offer a read tool that returns a whole note, one section, one block, or only its tasks or its tables. Images the note shows SHALL be returned as images the model can look at. Its results SHALL be marked untrusted.

#### Scenario: Show me the table
- **WHEN** the user asks "show me the budget table from my trip note" and the table has 30 rows
- **THEN** the answer shows a card with the table's header and first 20 rows and "Show whole table", which opens the note's preview at the table

#### Scenario: Looking at an image in a note
- **WHEN** the user asks "what does the screenshot in my visa note say?" and the screenshot shows the visa number
- **THEN** the answer gives the visa number from the screenshot

### Requirement: Note blocks show intact and safely
Cards SHALL show a note's blocks as Obsidian shows them: tables, task lists with their done state, code and callouts, with links between notes shown as links and Obsidian's comments hidden. Remote images SHALL NOT be loaded. A long table or code block SHALL show its first part with a way to see it whole.

#### Scenario: Remote image in a note
- **WHEN** a block shown in a card contains an image hosted on a website
- **THEN** the card shows a link with the image's text instead of loading it, and no network request is made

### Requirement: Vault images show as thumbnails
Images from the vault shown in a card SHALL show as thumbnails, at most 6 then "Show all", and open full screen with Share. VoiceOver SHALL read each as its file name and the note it is in, never the text read from it. When a cloud model received them, the card SHALL say "Sent to ChatGPT (OpenAI)".

#### Scenario: Note with eight images
- **WHEN** a card shows a note's eight images and ChatGPT answered
- **THEN** it shows 6 thumbnails and "Show all 8", VoiceOver reads the first as "visa.png, in Visa", and the card says "Sent to ChatGPT (OpenAI)"

### Requirement: Notes open in a preview, then in Obsidian
Tapping a cited note SHALL open an in-app preview at the cited section, with VoiceOver focus on its heading. The preview SHALL offer "Open in Obsidian" only when Obsidian is installed. IBuddy SHALL never open Obsidian by itself. A note that can no longer be found SHALL say so.

#### Scenario: Opening a cited note
- **WHEN** the user taps a note's citation and Obsidian is installed
- **THEN** a preview of the note opens at the cited section, and its "Open in Obsidian" button opens that note in Obsidian

#### Scenario: Obsidian not installed
- **WHEN** the user taps a citation of a PDF's page 4 and Obsidian isn't installed
- **THEN** the PDF opens in IBuddy at page 4, and no "Open in Obsidian" button is shown

#### Scenario: Cited note no longer there
- **WHEN** the user taps a citation in an old conversation whose note was deleted, moved, or whose vault was disconnected
- **THEN** the preview says "This note is no longer available", with no "Open in Obsidian"

### Requirement: The vault changes only when the user approves
Connecting, indexing, searching and reading SHALL NOT create, change, move or delete a file in the vault. A file SHALL change only through a write tool call the user approved in its confirmation, or a checkbox the user tapped. No vault write SHALL be "Always allowed". A write SHALL stay inside the vault and SHALL NOT delete, rename or move a note.

#### Scenario: Indexing leaves the vault untouched
- **WHEN** a vault is connected, indexed and searched
- **THEN** every file in the vault has the same contents and modification date as before

#### Scenario: Declined write
- **WHEN** the model asks to add "- test: 123" to Senhas and the user taps Don’t Add
- **THEN** Senhas is unchanged, and the model is told the user declined

#### Scenario: No Always allow for vault writes
- **WHEN** the confirmation for a vault write is shown, even after the user allowed other tools always
- **THEN** it offers only the action (Add, Create, Change, Remove or Save) and its Don’t button, never "Always allow"

#### Scenario: Edited approval must match what was shown
- **WHEN** the user edits the text in a confirmation for Senhas and, before approving, the note is moved or deleted, or the edit would turn the change into a removal
- **THEN** nothing is written and the answer says "The note changed in Obsidian. Nothing was written."

### Requirement: The model can add to notes and create them
`add_to_note` SHALL add text at the end of a note, or at the end of one of its sections, and SHALL create the note, or today's daily note from the vault's daily-note settings and template, when it doesn't exist. Its confirmation SHALL show the note and the exact text.

#### Scenario: Adding a line to a note
- **WHEN** the user says "add a new password called test, 123" and the model calls `add_to_note` on Senhas with "- test: 123"
- **THEN** the confirmation card is titled "Add to Note", shows Note "Senhas", a preview with the note's last lines and "+ - test: 123" marked as added, and the text "- test: 123" in a Markdown editor; after Add the note ends with that line and everything before it is unchanged

#### Scenario: Editing the text before adding
- **WHEN** the confirmation shows "- test: 123" and the user changes it in the editor to "- Test: 123 (garage)" and taps Add
- **THEN** the preview showed the edited line before Add, and the note ends with "- Test: 123 (garage)"

#### Scenario: Creating a note
- **WHEN** the user says "create a note called test 123 with the formula for acceleration" and approves
- **THEN** the vault has a new note *test 123.md* in the vault's folder for new notes, containing the text shown in the confirmation

#### Scenario: Adding a task to today's daily note
- **WHEN** the user says "add to my notes that I need to renew my passport", the vault has daily notes in *Daily* with the format YYYY-MM-DD and a template, and today's note doesn't exist
- **THEN** the confirmation says "Add to today's daily note (new, from your template)", and after Add *Daily/2026-12-21.md* exists with the template filled in and "- [ ] Renew my passport" at the end

#### Scenario: Adding under a heading
- **WHEN** the model adds "- Adapter" to Lisbon trip under the heading "Packing", which is followed by the heading "Budget"
- **THEN** "- Adapter" is the last line of the Packing section, before "Budget"

### Requirement: The model can change one exact passage
`edit_note` SHALL replace a passage only when it occurs exactly once in the note, and its confirmation SHALL show the passage before and after. When the note changed after the user approved, nothing SHALL be written.

#### Scenario: Ticking a bill by voice
- **WHEN** the user says "mark Unimed as paid" and the model calls `edit_note` on Contas mensais changing "- [ ] Unimed - 14" to "- [x] Unimed - 14"
- **THEN** the card is titled "Change Note", its preview shows "− - [ ] Unimed - 14" removed and "+ - [x] Unimed - 14" added with up to 3 lines around them, and after Change only that line differs

#### Scenario: Adding disguised as a change
- **WHEN** the model calls `edit_note` with find "- Cadeado: 1234-demo" and replace "- Cadeado: 1234-demo, - Outra: 5678-demo"
- **THEN** nothing is asked or written, and the model is told "To add, use add_to_note."

#### Scenario: The user extends the text
- **WHEN** the card for "- Cadeado: 1234-demo" shows a change and the user adds a line to the replacement in the editor
- **THEN** the user's text is written; the "To add, use add_to_note." refusal applies only to what the model asked, including a replacement that ends with the passage

#### Scenario: Removing a line
- **WHEN** the model asks to change "- [ ] Unimed - 14" to nothing
- **THEN** the card is titled "Remove from Note", shows the line as removed, and its button is Remove (destructive)

#### Scenario: Passage that isn't unique
- **WHEN** the model asks to change "- [ ] pay" and the note has that line twice
- **THEN** nothing is written and the model is told "That text is in the note 2 times. Quote more of it."

#### Scenario: Note changed after approval
- **WHEN** the user approves a change and the passage is edited in Obsidian before IBuddy writes
- **THEN** nothing is written, and the answer says "The note changed in Obsidian. Nothing was written."

### Requirement: The user can tick a note's checklist in the chat
A task list returned from the vault SHALL show under the answer as a checklist card, not as a table. Tapping a task SHALL tick or untick it in the note at once, without a confirmation, and only that task's box SHALL change. When the task's line is no longer in the note, nothing SHALL be written and the row SHALL say so.

#### Scenario: Showing the bills checklist
- **WHEN** the user asks "show me the checklist of bills I have to pay"
- **THEN** the answer has a checklist card titled Contas mensais with one row per task and its box ticked or not, and the answer's text doesn't repeat the list as a table

#### Scenario: Ticking a task from the card
- **WHEN** the user taps the empty box of "Unimed - 14"
- **THEN** the box is ticked, the note's line reads "- [x] Unimed - 14", and no other line changes

#### Scenario: Task changed in Obsidian
- **WHEN** the user taps a task whose line was edited in Obsidian after the card appeared
- **THEN** the note isn't changed, the box keeps its state, and the row says "The note changed in Obsidian"

#### Scenario: Vault disconnected
- **WHEN** the user opens an old conversation with a checklist card after disconnecting the vault
- **THEN** the rows show their state, can't be tapped, and the card says "Connect Personal in Sources to change this list"

#### Scenario: Reopened card
- **WHEN** the user reopens a conversation whose checklist card shows "Unimed - 14" as not done, after ticking it in Obsidian
- **THEN** the card shows it done, and a task removed from the note shows "No longer in the note" and can't be tapped

#### Scenario: Write that fails
- **WHEN** the user taps a task and the vault can't be opened
- **THEN** the box keeps its state, the row says "Couldn't change the note: Can't open Personal", VoiceOver announces it once, and an error haptic plays

### Requirement: The user can save a chat photo into the vault
`save_to_vault` SHALL save a photo or file from the user's current message into the vault's attachment folder as the original file, and embed it in a note. Its confirmation SHALL say that the original includes its location when it does.

#### Scenario: Saving a photo to a note
- **WHEN** the user sends a photo and says "save this to my Lisbon trip note", and approves
- **THEN** the original photo, with its full resolution and metadata, is in the vault's attachment folder, and Lisbon trip ends with an embed of it

#### Scenario: New note with text and a photo sent earlier
- **WHEN** the user sends a photo, then in a later message says "create a note teste 123 with the text teste 123 and that photo", with one vault connected and the model naming the vault "Obsidian"
- **THEN** one confirmation titled "Save to Vault" shows the photo's thumbnail, the new note teste 123 and its text, and after Save the note holds the text and the embed

#### Scenario: Photo from another conversation
- **WHEN** a write tool names a file sent in a different conversation
- **THEN** nothing is asked or written, and the model is told the file isn't in this conversation

#### Scenario: A file is readable only by an approved call in its own conversation
- **WHEN** a tool other than the approved `save_to_vault` call, or a call in another conversation, asks to read a file's bytes
- **THEN** it has no reader and nothing is read, and an id the approved call didn't list is refused

#### Scenario: Phone locked while saving
- **WHEN** the user approves saving a photo while the iPhone is locked and the file can't be read
- **THEN** nothing is written and the model is told the file can't be read while the iPhone is locked and to try again after unlocking, not that the file isn't in this conversation

#### Scenario: Confirmation for a photo with location
- **WHEN** the photo has a location
- **THEN** the confirmation says "includes its location" next to the file's name and size

### Requirement: ChatGPT may read the vault unless the user turns it off
Each vault SHALL have an "Allow ChatGPT (OpenAI) to read this vault" switch in Sources, on by default, with a footer saying what is sent. When it is off, nothing from the vault SHALL reach a cloud model, and a ChatGPT turn that needs it SHALL stop and offer to answer on the iPhone.

#### Scenario: Cloud switch after connecting
- **WHEN** a vault has just been connected
- **THEN** Sources shows "Allow ChatGPT (OpenAI) to read this vault" switched on, with the footer "When ChatGPT answers, the notes it reads are sent to OpenAI. Turning this off doesn't recall what was already sent."

#### Scenario: Vault kept on the device
- **WHEN** the switch is off and the user asks ChatGPT about their notes
- **THEN** no note content is sent to ChatGPT, and the turn stops with the card "This conversation has data that can't leave your device." and the button "Answer on-device"

#### Scenario: Vault allowed for ChatGPT
- **WHEN** the switch is on and the user asks ChatGPT about their notes
- **THEN** ChatGPT searches the vault and answers, citing the notes
