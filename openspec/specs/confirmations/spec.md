# confirmations Specification

## Purpose

Makes sure nothing changes, gets sent or gets deleted on the user's behalf without the user agreeing first, whether the request comes from the app, Siri or a quick action.

## Requirements

### Requirement: Side-effecting tools require confirmation
Before running a tool with effect `write`, `externalSend` or `destructive`, the agent SHALL show the user a confirmation. It describes the action in plain language, including the key arguments (for example, the reminder title and due date). The tool SHALL run only if the user approves.

#### Scenario: User approves a write
- **WHEN** the model calls a `write` tool and the user approves the confirmation
- **THEN** the tool runs once with the confirmed arguments

#### Scenario: User denies a write
- **WHEN** the model calls a `write` tool and the user denies the confirmation
- **THEN** the tool does not run
- **AND** the model is told the user declined, and can respond accordingly

#### Scenario: Read tools run without confirmation
- **WHEN** the model calls a tool with effect `read`
- **THEN** the tool runs without asking the user

#### Scenario: Confirmation dismissed without an answer
- **WHEN** the confirmation is dismissed, or the turn is cancelled, before the user answers
- **THEN** the tool does not run

### Requirement: Confirmation works from intents
When a turn runs from Siri, Shortcuts or the Action Button, confirmations SHALL use the system's intent confirmation UI and follow the same approve and deny rules.

#### Scenario: Confirm from Siri
- **WHEN** a write tool is requested during an intent-driven turn
- **THEN** the system confirmation prompt is shown, and the tool runs only if the user approves

### Requirement: Users can always allow a specific write tool
For `write` tools, the user MAY choose "always allow" for that tool, so it runs without asking in future turns. The choice SHALL be revocable in Settings, and SHALL stay attached to the tool even when the name the model sees for it changes (for example, when another plugin with a same-named tool is enabled). `externalSend` and `destructive` tools SHALL NOT offer "always allow" in this version.

#### Scenario: Always-allowed write runs without asking
- **WHEN** the user has chosen "always allow" for a write tool and the model calls it
- **THEN** the tool runs without a confirmation

#### Scenario: Revoking always-allow
- **WHEN** the user turns off "always allow" for a tool in Settings
- **THEN** the next call to that tool asks for confirmation again

#### Scenario: Always-allow survives a tool rename
- **WHEN** the user has always-allowed a write tool, and a plugin with a tool of the same name is then enabled so the model sees qualified names
- **THEN** the always-allowed tool still runs without a confirmation, and the other plugin's tool still asks

#### Scenario: Destructive tools cannot be always-allowed
- **WHEN** a confirmation is shown for an `externalSend` or `destructive` tool
- **THEN** no "always allow" option is offered

### Requirement: Destructive confirmations are marked
A confirmation for a tool with effect `destructive` SHALL look different from one for a `write`, in the app and in Siri: its approve button SHALL say "Delete" in the system's destructive style. A confirmation for any other effect SHALL keep the usual approve button.

#### Scenario: A delete confirmation is marked
- **WHEN** the model calls a `destructive` tool in the app
- **THEN** the confirmation's approve button says "Delete" in the destructive style, and no "always allow" is offered

#### Scenario: A write confirmation is not marked
- **WHEN** the model calls a `write` tool in the app
- **THEN** the confirmation's approve button is the usual one, not the destructive one

#### Scenario: A delete confirmation in Siri is marked
- **WHEN** an "Ask IBuddy" turn from Siri calls a `destructive` tool
- **THEN** Siri's confirmation offers "Delete" as a destructive action instead of "Continue"

### Requirement: A long confirmation stays usable at every text size
The whole confirmation, its reason line and its buttons SHALL be reachable at every text size, scrolling when they don't fit.

#### Scenario: A long confirmation at the largest text size
- **WHEN** a confirmation with a long summary and the reason line is shown at the largest accessibility text size
- **THEN** the user can scroll to read all of it and reach both buttons
