# Spec Delta

## MODIFIED Requirements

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

## ADDED Requirements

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
