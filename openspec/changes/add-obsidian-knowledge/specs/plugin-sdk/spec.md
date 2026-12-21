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
