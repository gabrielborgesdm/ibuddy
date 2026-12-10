# Spec Delta

## Purpose

Makes IBuddy one tap or one phrase away: from Siri, Shortcuts, Spotlight, Control Center and the Action Button, using the same agent, tools and confirmations as the app.

## ADDED Requirements

### Requirement: Ask IBuddy without opening the app
The system SHALL offer an "Ask IBuddy" action that takes a prompt, runs a full agent turn and returns the answer as spoken or displayed dialog, without bringing the app to the foreground. The action SHALL be available in Siri, Shortcuts and Spotlight.

#### Scenario: Ask from Siri
- **WHEN** the user says "Ask IBuddy what's on my reminders"
- **THEN** Siri responds with the assistant's answer and the app does not open

#### Scenario: Ask from Shortcuts with a prompt
- **WHEN** a shortcut runs "Ask IBuddy" with a prompt text
- **THEN** the shortcut receives the answer text as the action's output

#### Scenario: Ask when no provider is available
- **WHEN** "Ask IBuddy" runs and no model provider is available
- **THEN** the response explains why and suggests opening the app to fix it

### Requirement: Quick actions use the same confirmations
Side-effecting tools requested during a quick action SHALL ask for confirmation through the system's confirmation UI, and SHALL run only if the user approves.

#### Scenario: Add reminder from Siri
- **WHEN** the user says "Ask IBuddy to remind me to buy milk" and confirms the prompt
- **THEN** the reminder is created and Siri confirms it

#### Scenario: Deny from Siri
- **WHEN** the user denies the confirmation during a quick action
- **THEN** nothing is created and the response says so

### Requirement: Long turns hand off to the app
When a quick-action turn does not finish within its time budget, the response SHALL give the partial answer and offer to continue in IBuddy. Opening the app SHALL resume the same turn in its conversation.

#### Scenario: Slow turn hands off
- **WHEN** a quick-action turn exceeds its time budget
- **THEN** the response contains the partial answer and a "Continue in IBuddy" option

#### Scenario: Continue in IBuddy
- **WHEN** the user chooses "Continue in IBuddy" after a handoff
- **THEN** the app opens on that conversation and the turn completes there

#### Scenario: Handoff completes in background
- **WHEN** a handed-off turn completes while the app is still not open
- **THEN** the user receives a local notification with the answer, and tapping it opens the conversation

### Requirement: Open Quick Ask from Control Center and the Action Button
The system SHALL offer a control that opens the app directly on the Quick Ask panel with the keyboard ready. The control SHALL be placeable in Control Center and assignable to the Action Button.

#### Scenario: Action Button opens Quick Ask
- **WHEN** the Quick Ask control is assigned to the Action Button and the user presses it
- **THEN** the app opens on the Quick Ask panel with the text field focused

### Requirement: Quick actions are saved to history
Every quick-action exchange SHALL be saved as a conversation in the "General" project, so the user can see it and continue it in the app.

#### Scenario: Siri exchange appears in history
- **WHEN** the user completes an "Ask IBuddy" exchange from Siri
- **THEN** the exchange appears as a conversation in the app's history
