# Spec Delta

## ADDED Requirements

### Requirement: A plugin reaches only its own sources and files
The plugin context SHALL give each plugin a knowledge handle that registers, indexes and searches only that plugin's sources, and file access limited to the folders and files the user chose for that plugin. Knowledge SHALL NOT be a service another plugin can provide or require.

#### Scenario: File access is limited to the plugin's own folders
- **WHEN** a plugin asks to open a folder the user chose for another plugin
- **THEN** access is refused and the plugin gets an error

### Requirement: A tool result can carry images
A tool result SHALL be able to carry images next to its text. The agent SHALL prepare them as it prepares attachments before any model sees them.

#### Scenario: Image result reaches the model
- **WHEN** a tool returns a note's text and one image from the note, and the turn's model can read images
- **THEN** the model receives the text and the image, prepared like an attached photo

### Requirement: A plugin writes only inside its own folders
File access SHALL let a plugin create and change files only inside the folders the user chose for it, with coordinated writes, and SHALL let a write tool read the files the user sent in the same conversation only after its confirmation. A tool SHALL be able to declare that it is never "Always allowed".

#### Scenario: Write outside the plugin's folders
- **WHEN** a plugin asks to write a file in a folder chosen for another plugin
- **THEN** the write is refused with an error and nothing changes

#### Scenario: File from another conversation
- **WHEN** a write tool asks for a file the user sent in another conversation
- **THEN** it gets nothing

### Requirement: A confirmation can preview a change and take edits
A tool's confirmation SHALL be able to show labeled fields, a before/after preview of lines, and a Markdown field the user edits before approving. The tool SHALL receive the user's edits apart from the model's arguments.

#### Scenario: The user's edit reaches the tool
- **WHEN** the user changes a confirmation's Markdown field and approves
- **THEN** the tool receives the edited text, and the model's arguments are unchanged
