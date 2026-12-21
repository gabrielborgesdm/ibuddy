# Spec Delta

## Purpose

Lets IBuddy find, read and show the user's Obsidian vault on the device (its notes, PDFs, Office files and images), through the platform retrieval service, without changing the vault.

## ADDED Requirements

### Requirement: The user connects a vault by choosing its folder
Settings › Sources SHALL offer "Choose Vault Folder…", which opens the system folder picker and keeps access to the chosen folder across launches. A folder without Obsidian's settings folder SHALL be refused with a way to choose again. When access is lost, IBuddy SHALL say it can't open the vault and offer to choose it again.

#### Scenario: Nothing connected
- **WHEN** the user opens Sources with no vault connected
- **THEN** it shows "Choose Vault Folder…" with the hint "Vaults are usually in iCloud Drive › Obsidian or On My iPhone › Obsidian"

#### Scenario: Vault connected
- **WHEN** the user chooses their vault folder in iCloud Drive › Obsidian
- **THEN** Sources lists the vault by its name and starts indexing it

#### Scenario: Not a vault
- **WHEN** the user chooses a folder that has no `.obsidian` folder
- **THEN** IBuddy says "This folder isn't an Obsidian vault" and offers Choose Again, and nothing is indexed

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
- **THEN** the answer contains 14 March and ends with the chip "Note: Lisbon trip"

#### Scenario: Finding a note by what it's about
- **WHEN** the user asks "find that note about the apartment lease" and the note about it is titled "Rent 2026"
- **THEN** the answer names "Rent 2026" and cites it

#### Scenario: Answer from a PDF in the vault
- **WHEN** the user asks what "Report.pdf" in the vault says about a topic covered on its page 4
- **THEN** the answer uses the PDF's text, ends with the chip "File: Report.pdf", and Sources shows "Report.pdf, page 4"

### Requirement: The model can read a note or part of it
The plugin SHALL offer a read tool that returns a whole note, one section, one block, or only its tasks or its tables. Images the note shows SHALL be returned as images the model can look at. Its results SHALL be marked untrusted.

#### Scenario: Show me the table
- **WHEN** the user asks "show me the budget table from my trip note" and the table has 30 rows
- **THEN** the answer shows a card with the table's header and first 20 rows and "Show whole table", which opens the note's preview at the table

#### Scenario: Looking at an image in a note
- **WHEN** the user asks "what does the screenshot in my visa note say?" and the screenshot shows the visa number
- **THEN** the answer gives the visa number from the screenshot

### Requirement: Note blocks show intact and safely
Cards SHALL show a note's blocks as Obsidian shows them: tables, task lists with their done state (not tappable), code and callouts, with links between notes shown as links and Obsidian's comments hidden. Remote images SHALL NOT be loaded. A long table or code block SHALL show its first part with a way to see it whole.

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

### Requirement: The vault is never changed
The plugin SHALL only read the vault. No search, read or indexing step SHALL create, change, move or delete a file in it.

#### Scenario: Indexing leaves the vault untouched
- **WHEN** a vault is connected, indexed and searched
- **THEN** every file in the vault has the same contents and modification date as before

### Requirement: ChatGPT may read the vault unless the user turns it off
Each vault SHALL have an "Allow ChatGPT (OpenAI) to read this vault" switch in Sources, on by default, with a footer saying what is sent. When it is off, nothing from the vault SHALL reach a cloud model, and a ChatGPT turn that needs it SHALL stop and offer to answer on the iPhone.

#### Scenario: Cloud switch after connecting
- **WHEN** a vault has just been connected
- **THEN** Sources shows "Allow ChatGPT (OpenAI) to read this vault" switched on, with the footer "When ChatGPT answers, the notes it reads are sent to OpenAI. Turning this off doesn't recall what was already sent."

#### Scenario: Vault kept on the device
- **WHEN** the switch is off and the user asks ChatGPT about their notes
- **THEN** no note content is sent to ChatGPT, and the turn stops with the card "*Personal* stays on this iPhone" and the button "Answer on this iPhone"

#### Scenario: Vault allowed for ChatGPT
- **WHEN** the switch is on and the user asks ChatGPT about their notes
- **THEN** ChatGPT searches the vault and answers, citing the notes, and the Notes section of Sources says "Sent to ChatGPT (OpenAI)"
