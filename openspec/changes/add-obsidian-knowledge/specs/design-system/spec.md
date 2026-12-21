# Spec Delta

## ADDED Requirements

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
- **THEN** nothing is announced; focusing the row reads "Personal, indexing, 40 of 338 files"

#### Scenario: Wide table and long code in a card
- **WHEN** a card shows a 40-column table and a 500-line code block
- **THEN** the table scrolls sideways, the code shows 40 lines then "Show whole code block", and neither is clipped at the largest text size

#### Scenario: Task list in a card
- **WHEN** a card shows a task list with one done and one open task
- **THEN** VoiceOver reads them with the values "done" and "not done", and neither has the button trait
