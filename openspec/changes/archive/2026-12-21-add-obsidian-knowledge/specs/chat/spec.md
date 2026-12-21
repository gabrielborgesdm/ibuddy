# Spec Delta

## ADDED Requirements

### Requirement: Answers that cite notes list them as sources
A citation of a note or a vault file SHALL show as a chip titled with its name ("Lisbon trip", "Report.pdf"), and the answer's Sources SHALL list cited notes and files in a Notes section above Web, each with its title and where in it the passage is. A citation SHALL only open a document a tool returned in that turn; any other citation SHALL show as plain text.

#### Scenario: Note citation chip
- **WHEN** an answer cites the section "Return flight" of the note "Lisbon trip"
- **THEN** the sentence ends with a chip titled "Lisbon trip", VoiceOver reads it as "Note: Lisbon trip", and tapping it opens the note's preview at that section

#### Scenario: File citation chip
- **WHEN** an answer cites page 4 of "Report.pdf" in the vault
- **THEN** the chip is titled "Report.pdf", VoiceOver reads it as "File: Report.pdf", and the Sources row shows "Report.pdf" with "p. 4" below it

#### Scenario: Faked note citation
- **WHEN** an answer contains a note citation that names a note no tool returned in that turn
- **THEN** it shows as plain text and opens nothing

#### Scenario: Note citations never show raw while streaming
- **WHEN** an answer with note citations streams and finishes
- **THEN** each appears as a chip once it has fully arrived, and no bracket or `ibuddy-source` text is visible at any point

#### Scenario: Sources with notes and web pages
- **WHEN** an answer cited two notes and one web page
- **THEN** its Sources reads "Sources, 3" and lists the two notes under Notes, each with its title and section, above the web page under Web

### Requirement: The conversation says when IBuddy searches or reads notes
While the model searches the vault, the status line SHALL say "Searching your notes…"; while it reads a note, "Reading <note title>…". VoiceOver SHALL announce each step once. When search matched by words only, a footnote under the answer SHALL say so with the reason, once per answer.

#### Scenario: Status while reading a long-titled note
- **WHEN** the model reads a note whose title is 80 characters long, at the largest accessibility text size
- **THEN** the status line reads "Reading <title>…" in full, wrapping and not cut off, and VoiceOver announces it once

#### Scenario: Sources are the same after a reload
- **WHEN** an answer links one note and a card in the same turn opens another, and the conversation is closed and opened again
- **THEN** the chat holds the same notes live and after the reload (those the answer links and those its cards open, not the other search hits), Sources lists the note the answer links, and the card's Open works in both

#### Scenario: An id opens only a note of its own turn
- **WHEN** two turns each cite a note and the user opens a link in the first answer
- **THEN** the link opens the note of its own turn, and an id issued in another turn opens nothing

#### Scenario: Notes found before a stop can still be cited after it
- **WHEN** a turn finds notes, stops, and the user answers with another model or resumes
- **THEN** the answer that follows can cite those notes, and their links open

#### Scenario: Words-only footnote
- **WHEN** an answer used two searches that both matched by words only because the model is still downloading
- **THEN** one footnote under the answer says "Searched your notes by words only: the search model is still downloading.", and VoiceOver reads it after the answer, because the footnote is part of the answer's own view

#### Scenario: Footnote when the model isn't downloaded
- **WHEN** an answer searched by words only because the search model isn't downloaded
- **THEN** the footnote has a "Download Search Model…" button that asks "Download the search model?" in place, and after Download the footnote says "Downloading the search model. Answers will improve when it's ready."

#### Scenario: Status while writing
- **WHEN** the user approved adding text to Senhas
- **THEN** the status line says "Adding to Senhas…" until the write finishes; creating a note says "Creating test 123…", a change "Changing Contas mensais…", the daily note "Adding to today's daily note…", and a photo "Saving IMG_1234.heic to your vault…"

### Requirement: Checklists in answers read as checklists
A Markdown task list in an answer, "- [ ]" and "- [x]", SHALL show as checkboxes in a secondary color, read by VoiceOver as "<text>, done" and "<text>, not done", and SHALL NOT be tappable. A note citation written with "https://" in front of the note link SHALL open the note's preview, never the browser.

#### Scenario: Task list written by the model
- **WHEN** an answer contains "- [x] Rent" and "- [ ] Insurance"
- **THEN** they show as a ticked and an empty box, not as text with brackets

#### Scenario: Note cited by its path
- **WHEN** the on-device model writes "[Senhas](Pessoal/Senhas.md)" and the turn read that note
- **THEN** it shows as the note's chip and opens its preview; a path the turn didn't read shows as plain text

#### Scenario: Image follow-up fails on the device
- **WHEN** the on-device model reads a note with an image and the follow-up request with the image fails
- **THEN** the answer is written from the note's text without the image, and "Something went wrong" isn't shown

#### Scenario: Note link with https in front
- **WHEN** the on-device model cites a note as "([roteiro](https://ibuddy-source://s1jw))" and the id is in the answer's ledger
- **THEN** it shows as the note's chip and opens its preview
