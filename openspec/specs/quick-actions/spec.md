# quick-actions Specification

## Purpose

Makes IBuddy one tap or one phrase away: from Siri, Shortcuts, Spotlight, Control Center and the Action Button, using the same agent, tools and confirmations as the app.

## Requirements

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

#### Scenario: Ask while the device is locked
- **WHEN** the user asks IBuddy from Siri or Shortcuts while the device is locked
- **THEN** the system asks them to unlock the device first, and IBuddy reads nothing and answers nothing until they have

#### Scenario: Siri dismissed mid-turn
- **WHEN** the user dismisses Siri while an "Ask IBuddy" turn is running
- **THEN** the turn is cancelled and no pending tool runs
- **AND** the exchange so far is saved in history, marked as stopped

### Requirement: Quick actions use the same confirmations
Side-effecting tools requested during a quick action SHALL ask for confirmation through the system's confirmation UI, and SHALL run only if the user approves.

#### Scenario: Add reminder from Siri
- **WHEN** the user says "Ask IBuddy to remind me to buy milk" and confirms the prompt
- **THEN** the reminder is created and Siri confirms it

#### Scenario: Deny from Siri
- **WHEN** the user denies the confirmation during a quick action
- **THEN** nothing is created and the response says so

### Requirement: Quick actions ask for permissions in place, with a fallback
When a quick-action turn needs a system permission the user has not been asked for yet, the system permission prompt SHALL be requested without opening the app. If the system cannot show the prompt from the quick action, or it is not answered within a short wait, the response SHALL say that access is needed and offer to continue in IBuddy, where the permission is requested and the original request completes.

#### Scenario: Permission granted from Siri
- **WHEN** "Ask IBuddy what's on my reminders" runs from Siri for the first time and the user allows Reminders access in the system prompt
- **THEN** Siri answers with the reminders and the app does not open

#### Scenario: Permission prompt unavailable from Siri
- **WHEN** "Ask IBuddy what's on my reminders" runs from Siri for the first time and the system prompt cannot be shown or is not answered in time
- **THEN** the response says IBuddy needs access to Reminders and offers "Continue in IBuddy"
- **AND** choosing it opens the app, which asks for access and then answers the original request

### Requirement: Long turns hand off to the app
When a quick-action turn does not finish within its time budget, the response SHALL give the partial answer and offer to continue in IBuddy. The turn SHALL keep running in the app for as long as the system allows, and opening the app SHALL show the same turn in its conversation, resuming it if it was interrupted. Time spent waiting for the user to answer a confirmation SHALL NOT count toward the time budget.

#### Scenario: Slow turn hands off
- **WHEN** a quick-action turn exceeds its time budget
- **THEN** the response contains the partial answer and a "Continue in IBuddy" option

#### Scenario: Continue in IBuddy
- **WHEN** the user chooses "Continue in IBuddy" after a handoff
- **THEN** the app opens on that conversation and the turn completes there

#### Scenario: Handoff completes in background
- **WHEN** a handed-off turn completes while the app is still not open
- **THEN** the user receives a local notification that the answer is ready, without the answer in it, and tapping it opens the conversation where the answer is shown

#### Scenario: Confirmation time does not count toward the budget
- **WHEN** the user takes longer than the time budget to answer a confirmation prompt during a quick action, and then approves
- **THEN** the turn does not hand off because of that wait, and the tool runs

#### Scenario: Confirmation needed after handoff
- **WHEN** a handed-off turn, still running while the app is not open, calls a tool that needs confirmation
- **THEN** the tool waits, the user receives a local notification that IBuddy needs their approval, without saying what the tool will do, and the tool runs only after they approve in the app

#### Scenario: Handoff interrupted by the system
- **WHEN** the system stops the app before a handed-off turn completes
- **THEN** opening the conversation shows the partial answer, and continuing it completes the turn without repeating tools that already completed

### Requirement: Open Quick Ask from Control Center and the Action Button
The system SHALL offer a control that opens the app directly on a new conversation, shown the same way as any saved conversation, with the keyboard ready. The control SHALL be placeable in Control Center and assignable to the Action Button.

#### Scenario: Action Button opens Quick Ask
- **WHEN** the Quick Ask control is assigned to the Action Button and the user presses it
- **THEN** the app opens on a new conversation with the text field focused

### Requirement: Quick actions are saved to history
Every quick-action exchange SHALL be saved as a conversation in the "General" project, so the user can see it and continue it in the app.

#### Scenario: Siri exchange appears in history
- **WHEN** the user completes an "Ask IBuddy" exchange from Siri
- **THEN** the exchange appears as a conversation in the app's history

### Requirement: Spoken answers leave out citation links
When "Ask IBuddy" returns an answer that cites web pages, the spoken or displayed dialog SHALL leave out the citation links and URLs, keeping the link text where it is part of a sentence. The action's output value SHALL keep the answer as written, links included.

#### Scenario: Siri answer after a search
- **WHEN** the user asks Siri "Ask IBuddy what's the latest iOS version" and ChatGPT answers with an inline citation link
- **THEN** Siri says the answer without reading any URL or citation marker aloud

#### Scenario: Shortcut output keeps the links
- **WHEN** a shortcut runs "Ask IBuddy" and the answer cites a web page
- **THEN** the shortcut receives the answer with its citation link

#### Scenario: Search from Siri forces confirmation
- **WHEN** an "Ask IBuddy" turn from Siri searches the web and then calls a write tool the user always-allowed
- **THEN** the confirmation is shown in Siri anyway, and says it is asking because this conversation used results from the web (the same line covers an attachment, which is untrusted too)

#### Scenario: Siri asks while offline
- **WHEN** the user asks Siri a question with ChatGPT as the default provider and the device is offline
- **THEN** Siri says ChatGPT can't be reached, and no search runs
