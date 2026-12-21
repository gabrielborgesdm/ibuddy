# Spec Delta

## ADDED Requirements

### Requirement: A plugin's results are as strict as the sources it owns
The data policy and trust of a plugin's tool result SHALL be the strictest of the tool's declaration, the plugin's policy, the result's own claim and every source the plugin owns, whether the tool read through the search service or directly from files.

#### Scenario: Reading a note from a vault kept on the device
- **WHEN** a vault is set to stay on the device, and in a ChatGPT turn the model reads one of its notes directly
- **THEN** the note's content is not sent to ChatGPT, and the turn stops and offers to answer on the iPhone

### Requirement: Images from tools are prepared like attachments
Images a tool returns SHALL be downscaled, re-encoded without location, camera, date or other embedded metadata, and passed to the model as untrusted content, before they are sent or stored.

#### Scenario: Vault photo sent without its location
- **WHEN** the model reads a note that shows a photo carrying GPS data, in a turn answered by ChatGPT with the vault allowed
- **THEN** the image ChatGPT receives has no location or camera data, and a write tool called later in the turn asks for confirmation

### Requirement: Search indexes are protected and removable
An index of the user's documents SHALL be stored only in IBuddy's own container, protected until the first unlock after a restart, and SHALL NOT be readable by plugins other than the source's owner. It SHALL be deleted when its source is disconnected or the app's data is erased.

#### Scenario: Index after a restart
- **WHEN** the iPhone restarts and hasn't been unlocked yet, and a background task tries to update the index
- **THEN** the index is not read or written until the first unlock
