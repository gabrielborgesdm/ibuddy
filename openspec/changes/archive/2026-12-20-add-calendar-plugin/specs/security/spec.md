# Spec Delta

## MODIFIED Requirements

### Requirement: Untrusted content forces confirmation of side effects
After untrusted content has entered a turn, every tool with effect `write`, `externalSend` or `destructive` SHALL require confirmation for the rest of that turn, even when the user chose "always allow" for that tool. Untrusted content enters a turn through a tool result, or through earlier history included in the request: messages from a turn that contained untrusted content stay marked as untrusted.

#### Scenario: Untrusted content forces confirmation
- **WHEN** an untrusted tool result entered the turn and the model then calls a write tool the user always-allowed
- **THEN** the confirmation is shown anyway, and says it is asking because this conversation used content that someone else may have written

#### Scenario: Trusted-only turn respects always-allow
- **WHEN** no untrusted content entered the turn and the model calls a write tool the user always-allowed
- **THEN** the tool runs without a confirmation

#### Scenario: Untrusted history taints the next turn
- **WHEN** an earlier turn in the conversation received untrusted content that is still included in the request, and the model calls a write tool the user always-allowed
- **THEN** the confirmation is shown anyway

### Requirement: Web search results are untrusted content
A turn in which the model searched the web SHALL count as having received untrusted content from the moment the search starts. Every side-effecting tool called after it in that turn SHALL require confirmation, and the turn's messages SHALL stay marked as untrusted in later requests.

#### Scenario: Search forces confirmation
- **WHEN** ChatGPT searches the web and then, in the same response, calls a write tool the user always-allowed
- **THEN** the confirmation is shown anyway, and says it is asking because this conversation used content that someone else may have written (the same line covers attachments and any other untrusted result)

#### Scenario: Confirmation denied after a search
- **WHEN** ChatGPT searches the web, calls a write tool, and the user denies the confirmation
- **THEN** the tool doesn't run, and the model is told it was declined

#### Scenario: Confirmation granted after a search
- **WHEN** ChatGPT searches the web, calls a write tool, and the user confirms it
- **THEN** the tool runs once

#### Scenario: Searched answer taints the next turn
- **WHEN** an earlier turn searched the web and is still included in the request, and the model calls a write tool the user always-allowed
- **THEN** the confirmation is shown anyway

#### Scenario: Turn without a search respects always-allow
- **WHEN** ChatGPT answers without searching, no other untrusted content entered the turn, and the model calls a write tool the user always-allowed
- **THEN** the tool runs without a confirmation
