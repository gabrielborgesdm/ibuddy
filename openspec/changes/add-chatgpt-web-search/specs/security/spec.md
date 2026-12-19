# Spec Delta

## ADDED Requirements

### Requirement: Web search results are untrusted content
A turn in which the model searched the web SHALL count as having received untrusted content from the moment the search starts. Every side-effecting tool called after it in that turn SHALL require confirmation, and the turn's messages SHALL stay marked as untrusted in later requests.

#### Scenario: Search forces confirmation
- **WHEN** ChatGPT searches the web and then, in the same response, calls a write tool the user always-allowed
- **THEN** the confirmation is shown anyway, and says it is asking because this conversation used results from the web (the same line covers an attachment, which is untrusted too)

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

### Requirement: Source links open only when tapped, and only on the web
Saved and shown sources SHALL be limited to `http` and `https` URLs. Showing an answer's sources SHALL NOT make network requests, and a source SHALL open only when the user taps it. A link inside an answer SHALL be shown as a link only if it is an `http`, `https`, `mailto` or `tel` URL. Any other link SHALL be shown as plain text.

#### Scenario: Showing sources loads nothing
- **WHEN** the user opens an answer's Sources list
- **THEN** no network request is made until the user taps a source

#### Scenario: Non-web link is never offered
- **WHEN** a citation's URL uses a scheme other than `http` or `https`, such as `javascript:` or an app's custom scheme
- **THEN** it is neither saved nor shown as a source

#### Scenario: Answer link with an app scheme doesn't open
- **WHEN** an answer contains a markdown link to `shortcuts://run-shortcut?name=Delete`
- **THEN** its text is shown as plain text, not as a link, and tapping it opens nothing and launches no other app
