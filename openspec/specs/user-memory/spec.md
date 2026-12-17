# user-memory Specification

## Purpose

Lets the user tell IBuddy a few lasting facts about themselves (for now, name and home city), so answers are personal without repeating them every time.

## Requirements

### Requirement: Users can edit profile facts
The user SHALL be able to set, change and clear their name and home city in Settings → Memory. The values SHALL persist across launches.

#### Scenario: Set home city
- **WHEN** the user sets their home city to "Lisbon" in Settings → Memory
- **THEN** after relaunching the app, Settings → Memory still shows "Lisbon"

#### Scenario: Clear a fact
- **WHEN** the user clears their home city
- **THEN** no home city is stored

### Requirement: Profile facts are given to the model as context
Profile facts that are set SHALL be included in each turn's context. Facts that are not set SHALL be omitted.

#### Scenario: Name used in context
- **WHEN** the user's name is set to "Gabriel" and they send a message
- **THEN** the context sent to the model includes the name "Gabriel"

#### Scenario: Unset facts are omitted
- **WHEN** no profile facts are set
- **THEN** the context sent to the model contains no profile section

### Requirement: Profile facts respect cloud consent
Profile facts SHALL be sent to cloud providers only if the user has allowed it in Settings → Memory. The default is allowed. When it isn't allowed, cloud requests SHALL omit the facts rather than forcing on-device routing.

#### Scenario: Profile excluded from cloud
- **WHEN** the user has disallowed sharing memory with cloud models and a cloud provider serves the turn
- **THEN** the request contains no profile facts
