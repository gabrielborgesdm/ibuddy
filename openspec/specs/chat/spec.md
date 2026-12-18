# chat Specification

## Purpose

The in-app conversation experience: sending messages, watching answers stream in, stopping them, and finding past conversations, which are organized into projects (starting with "General").

## Requirements

### Requirement: Answers stream into the conversation
When the user sends a message, the assistant's answer SHALL appear progressively as it streams. While it is streaming, the composer SHALL offer a stop control instead of send.

#### Scenario: Streaming answer
- **WHEN** the user sends "hello"
- **THEN** the assistant message appears and grows as fragments arrive
- **AND** the send control becomes a stop control until the answer finishes

#### Scenario: Stop a streaming answer
- **WHEN** the user taps stop while an answer is streaming
- **THEN** streaming stops, the partial answer is kept and marked as stopped, and the send control returns

### Requirement: Errors are shown in the conversation with a retry
When a turn fails, the conversation SHALL show the error's user-presentable message, and a retry action that resends the same message.

#### Scenario: Turn fails and is retried
- **WHEN** a turn fails because the model is unavailable, and the user taps retry after it becomes available
- **THEN** the same message is sent again and the answer streams normally

### Requirement: Conversations persist and belong to a project
Every conversation SHALL belong to exactly one project. A project named "General" SHALL always exist, and new conversations SHALL go into it unless another project is chosen. Conversations, and the messages within them, SHALL persist across app launches.

#### Scenario: General project exists on first launch
- **WHEN** the app launches for the first time
- **THEN** a project named "General" exists and contains no conversations

#### Scenario: Conversation survives relaunch
- **WHEN** the user has a conversation and the app is relaunched
- **THEN** the conversation and all its messages are shown in history

#### Scenario: New conversation shows the whole thread
- **WHEN** the user starts a new conversation and sends two messages
- **THEN** both questions and both answers are shown, the same as when the conversation is reopened from history

#### Scenario: Empty new conversation is not kept
- **WHEN** the user starts a new conversation and leaves it without sending anything
- **THEN** no empty conversation appears in history

#### Scenario: Deleting a conversation removes its messages
- **WHEN** the user deletes a conversation
- **THEN** the conversation and all its messages no longer exist

### Requirement: Conversations get automatic titles
A new conversation SHALL be titled from its first user message. The user MAY rename it.

#### Scenario: Automatic title
- **WHEN** the user starts a conversation with "remind me to buy milk tomorrow"
- **THEN** the conversation gets a short title derived from that message

#### Scenario: Rename a conversation
- **WHEN** the user renames a conversation to "Groceries"
- **THEN** history shows "Groceries" as its title, including after the app is relaunched

### Requirement: Assistant answers render markdown
Assistant messages SHALL render markdown, including paragraphs, emphasis, lists, links, block quotes and code blocks, both while streaming and after.

#### Scenario: List in an answer
- **WHEN** the assistant answers with a markdown bulleted list
- **THEN** the list renders as a list, not as raw markdown characters
