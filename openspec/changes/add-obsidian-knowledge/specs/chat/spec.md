# Spec Delta

## ADDED Requirements

### Requirement: Answers that cite notes list them as sources
A citation of a note or a vault file SHALL show as a chip naming it ("Note: Lisbon trip", "File: Report.pdf"), and the answer's Sources SHALL list cited notes and files in a Notes section above Web, each with its title and where in it the passage is. A citation SHALL only open a document a tool returned in that turn; any other citation SHALL show as plain text.

#### Scenario: Note citation chip
- **WHEN** an answer cites the section "Return flight" of the note "Lisbon trip"
- **THEN** the sentence ends with a chip that reads "Note: Lisbon trip", VoiceOver reads "Source: note Lisbon trip, section Return flight", and tapping it opens the note's preview at that section

#### Scenario: File citation chip
- **WHEN** an answer cites page 4 of "Report.pdf" in the vault
- **THEN** the chip reads "File: Report.pdf" and VoiceOver reads "Source: file Report.pdf, page 4"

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

#### Scenario: Words-only footnote
- **WHEN** an answer used two searches that both matched by words only because the model is still downloading
- **THEN** one footnote under the answer says "Searched your notes by words only: the search model is still downloading", and VoiceOver reads it after the answer
