# Spec Delta

## ADDED Requirements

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
