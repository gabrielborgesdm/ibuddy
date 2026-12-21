# knowledge Specification

## Purpose

A retrieval service built into the platform: plugins and app features register sources of the user's documents, and the service indexes them and finds passages or whole documents by meaning and by words, in any language, on the device.

## Requirements

### Requirement: Search finds passages by meaning in any language
Search SHALL rank passages by meaning and by words together, so a query finds a passage it shares no words with, in another language, or by an exact name or code. No step SHALL depend on the language of the query or the document: no word lists, stemmers or language detection that changes behavior.

#### Scenario: Reworded question finds the passage
- **WHEN** a note says the return flight is on 14 March and the user asks "when do I come back from the trip?"
- **THEN** that passage is among the first five results

#### Scenario: Question in another language than the note
- **WHEN** a note written in Portuguese holds the answer and the question is asked in English
- **THEN** that passage is among the first five results

#### Scenario: Exact code is found
- **WHEN** a note contains the booking code "XK7Q2P" and the query is that code
- **THEN** the passage with the code is the first result

### Requirement: A source's structure is kept in its passages
A passage SHALL never split a table, a list, a task list, a code block or a callout, and SHALL carry its document's title and heading path. A search SHALL return at most one passage per document unless asked for passages, and each result SHALL say its document, location and kind of block.

#### Scenario: Table returned whole
- **WHEN** a search matches a row of a 12-row table
- **THEN** the result holds the whole table with its header row, and names the note and the heading it sits under

### Requirement: Each source belongs to the plugin that registered it
A plugin SHALL register, index and search only its own sources. It SHALL NOT be able to read, search or learn of another plugin's sources.

#### Scenario: Another plugin can't search the vault
- **WHEN** the Obsidian plugin has registered a vault and another plugin searches for a word that only the vault contains
- **THEN** that plugin's search returns nothing from the vault

### Requirement: Search works by words while meaning-based search can't run
When meaning-based search can't run, search SHALL still answer by matching words, and each result SHALL carry one of these reasons: "the search model isn't downloaded", "the search model is still downloading", "the search model is loading", "the search model can't run on this iPhone", "still indexing (40 of 338 files)".

#### Scenario: Search while the model downloads
- **WHEN** the search model is still downloading and the user asks a question about their notes
- **THEN** the answer uses results matched by words, and under the answer a footnote says "Searched your notes by words only: the search model is still downloading."

### Requirement: The search model downloads with the user's agreement
The search model SHALL be downloaded only after the user agrees, SHALL ask before using cellular data, and SHALL show its size and progress with a way to cancel. A failed or rejected download SHALL say why and offer to try again. Builds for development MAY include the model instead.

#### Scenario: Download asks first
- **WHEN** the user connects their first source and the search model isn't on the device
- **THEN** IBuddy asks "Download the search model?" with "273 MB. Lets IBuddy find notes by meaning. Until then it matches words only." and the buttons Download and Not Now, and nothing is downloaded until the user taps Download

#### Scenario: Download declined
- **WHEN** the user taps Not Now
- **THEN** the source's row says "Searching by words only: the search model isn't downloaded" with no button, and the Search Model row says "Not downloaded. Searches match words only." with "Download Search Model…"

#### Scenario: Cellular download waits for permission
- **WHEN** the user agreed to the download and the device is on a cellular connection only
- **THEN** IBuddy asks "Download over cellular? 273 MB" with Use Cellular and Wait for Wi-Fi, and after Wait for Wi-Fi the row says "Waiting for Wi-Fi"

#### Scenario: Download fails
- **WHEN** the download stops because the network is lost, or the file doesn't match what the app expects
- **THEN** the row says "Couldn't download the search model" with Try Again, any partial or rejected file is deleted, and search keeps working by words

#### Scenario: Not enough storage
- **WHEN** the device doesn't have room for the search model
- **THEN** the row says "Not enough storage. The search model needs 273 MB" with Try Again

#### Scenario: Model can't run
- **WHEN** the downloaded model fails its check on this device
- **THEN** the row says "Searching by words only: the search model can't run on this iPhone", with no retry, and search keeps working by words

### Requirement: Sources show their indexing status
Settings SHALL list each connected source with its status, using the copy in the design, counted in files: preparing the search model, adding search by meaning, indexing, paused, up to date, files still in iCloud, files that couldn't be read, words only, and index errors. Indexing SHALL continue in the background when the app is not in use.

#### Scenario: Indexing progress
- **WHEN** a vault of 338 files is being indexed for the first time
- **THEN** its row says "Indexing 40 of 338 files" with a progress bar, and searching it already works by words

#### Scenario: Up to date
- **WHEN** indexing has finished
- **THEN** the row says "Updated just now · 163 notes, 25 PDFs, 150 images"

#### Scenario: Files still in iCloud
- **WHEN** 12 files of the vault aren't downloaded from iCloud yet
- **THEN** the row says "12 files are still in iCloud" with a Download button, and those files are indexed once they arrive

#### Scenario: Files that couldn't be read
- **WHEN** 3 files couldn't be read
- **THEN** the row says "3 files couldn't be read", and tapping it lists each file's name with the reason

#### Scenario: Search model status in Sources
- **WHEN** a vault is connected and the search model isn't downloaded
- **THEN** the Search Model row says "Not downloaded. Searches match words only." with "Download Search Model…", when it is loading it says "Loading the search model…", and on an iPhone where it can't run it says "Can't run on this iPhone. Searches match words only." with no button

#### Scenario: No download question when the model is there
- **WHEN** the user connects a vault and the search model is already on the iPhone
- **THEN** IBuddy doesn't ask to download it

#### Scenario: Indexing while the phone is locked
- **WHEN** the phone has been unlocked once since it restarted, is now locked, and the background task updates the index
- **THEN** the index is read and updated
- **THEN** the index is read and updated, because its folder is protected until the first unlock and not while the phone is locked
#### Scenario: A write is found right away
- **WHEN** the user approves adding "- test: 123" to Senhas and then asks "what is the test password?"
- **THEN** the search finds the new line

#### Scenario: Index stays current
- **WHEN** the user edits a note in Obsidian, returns to IBuddy and asks about the new text within a minute
- **THEN** the new text is found, without the user reindexing

### Requirement: A disconnected source leaves nothing behind
Disconnecting a source SHALL delete its index and everything IBuddy stored from it, after a confirmation that says the user's own files are not changed.

#### Scenario: Disconnect deletes the index
- **WHEN** the user taps Disconnect and confirms "Disconnect *Personal*? The search index on this iPhone is deleted. Your notes aren't changed."
- **THEN** its index is deleted, searching returns nothing from it, and no file in the vault is changed

#### Scenario: Disconnect cancelled
- **WHEN** the user taps Disconnect and then Cancel
- **THEN** the vault stays connected and its index is kept
