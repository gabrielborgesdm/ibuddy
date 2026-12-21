# plugin-sdk Specification

## Purpose

Defines what a plugin declares and contributes (identity, tools, result cards, context, settings, permissions, data policy), so first-party and community plugins extend IBuddy in one consistent, safe way.

## Requirements

### Requirement: Plugins declare a manifest
Every plugin SHALL declare a manifest with: a unique id, name, version, the SDK version it targets, a summary, a category, the system permissions it needs, the services it provides and requires, and its data policy (`cloudAllowed`). The app SHALL refuse to load a plugin whose manifest is invalid. The app SHALL load a plugin only if it targets the same SDK major version as the app; while the major version is 0, the minor version SHALL match too.

#### Scenario: Valid plugin is listed
- **WHEN** a plugin with a valid manifest is registered
- **THEN** it appears in Settings → Plugins with its name and summary

#### Scenario: Duplicate plugin id is rejected
- **WHEN** two registered plugins declare the same id
- **THEN** the second is not loaded and a developer-facing error names both plugins

#### Scenario: Incompatible SDK version is rejected
- **WHEN** the app's SDK is 0.1.0 and a plugin targets SDK 0.2.0
- **THEN** the plugin is not loaded and Settings shows it as incompatible

### Requirement: Tools declare their effect, trust and parameters
Every tool SHALL declare: a name unique within the app, a description, a parameter schema, an effect (`read`, `write`, `externalSend` or `destructive`), and an output trust (`trusted` or `untrusted`). A tool result MAY make the trust or data policy stricter, but never looser.

#### Scenario: Tool name collision
- **WHEN** two plugins declare a tool with the same name
- **THEN** the app keeps both by qualifying the names with the plugin id, and the model sees distinct names

#### Scenario: Result cannot loosen trust
- **WHEN** an untrusted tool returns a result that claims to be trusted
- **THEN** the result is treated as untrusted

### Requirement: Plugins can contribute result cards
A tool result MAY include structured attachments, which the plugin renders as cards using the shared design system. When a plugin provides no card for an attachment, a generic card SHALL be shown.

#### Scenario: Plugin card rendered
- **WHEN** a tool returns an attachment that its plugin renders
- **THEN** the plugin's card appears below the assistant message

#### Scenario: Generic card fallback
- **WHEN** a tool returns an attachment that no plugin renders
- **THEN** a generic card with the attachment's title and summary is shown

### Requirement: Plugins request system permissions lazily
Plugins SHALL request system permissions only when one of their tools first needs them. A denied permission SHALL lead to a clear tool error that the model can explain, plus a way to open Settings.

#### Scenario: Permission requested on first use
- **WHEN** a tool that needs a permission runs for the first time
- **THEN** the system permission prompt is shown before the tool proceeds

#### Scenario: Permission denied
- **WHEN** the user has denied a permission that a tool needs
- **THEN** the tool fails with a "permission denied" error naming the permission
- **AND** the result carries an "Open Settings" action, which the UI shows as a button

### Requirement: Plugins can be enabled and disabled
The user SHALL be able to enable or disable each plugin in Settings. Disabled plugins contribute no tools, context or cards, and their stored data is kept.

#### Scenario: Disabling a plugin
- **WHEN** the user disables a plugin
- **THEN** its tools and context stop being offered from the next turn onward

#### Scenario: Re-enabling keeps plugin data
- **WHEN** a plugin stored a value, and the user disables and then re-enables it
- **THEN** the plugin reads back the value it stored before

### Requirement: Plugins get isolated storage
Each plugin SHALL get its own storage area and its own secret namespace. A plugin SHALL NOT be able to read another plugin's storage or secrets.

#### Scenario: Storage isolation
- **WHEN** two plugins write a value under the same key
- **THEN** each plugin reads back only its own value

### Requirement: A plugin's summary says when it is needed
A plugin's summary SHALL say what its data or actions are, because it is what tells the assistant when the plugin is needed. A manifest SHALL NOT carry words or phrases for routing. Before a plugin's tools are offered, the model SHALL learn about the plugin only from its id, its name and its summary, presented as a description of the plugin. The summary SHALL be at most 200 characters, on one line, with no control characters, or the manifest is invalid.

#### Scenario: The summary routes the plugin
- **WHEN** a plugin's summary says it reads and adds the user's reminders, the on-device model is answering, and the user asks "me lembra de comprar leite amanhã"
- **THEN** the plugin's opener is described by its name and summary, with nothing else from its manifest, and the model opens it and calls `add_reminder`

#### Scenario: A summary that is too long is rejected
- **WHEN** a plugin's summary is longer than 200 characters or holds a line break
- **THEN** the plugin is not loaded and a developer-facing error names the plugin and the summary rule

### Requirement: Some tool names are reserved
A plugin's tool SHALL NOT be named `reply` or have a name that starts with `open_`, because the on-device provider uses those names for its own tools. Such a tool SHALL be left out of the tools offered to the model, with a developer-facing error that names the plugin and the tool.

#### Scenario: A tool with a reserved name is left out
- **WHEN** an enabled plugin returns a tool named `open_calendar`
- **THEN** that tool is never offered to the model, the plugin's other tools are, and a developer-facing error names the plugin and the tool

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
