# context-budget Specification

## Purpose

Keeps every request within the chosen model's context window, so long conversations and large tool results don't fail, and especially so they fit the small on-device window.

## Requirements

### Requirement: Requests fit the model's context window
Before each model call, the agent SHALL make sure the whole request, with its tool definitions and attachments, fits the window of the model serving the turn. It SHALL always keep the system context, the current message's typed text and images, and the current turn's tool calls and results; attached text MAY be truncated. Older history is dropped first, oldest message first. A turn that moves to another provider SHALL be fitted again to its window before sending.

#### Scenario: Long history is trimmed oldest-first
- **WHEN** a conversation's history exceeds the model's context window
- **THEN** the oldest messages are left out of the request until it fits
- **AND** the current user message is always included

#### Scenario: Current turn is never trimmed
- **WHEN** trimming is needed during a turn with tool calls
- **THEN** the current turn's tool calls and results are kept

#### Scenario: Tool definitions count toward the budget
- **WHEN** the history alone fits the window, but the history plus the offered tool definitions does not
- **THEN** older history is trimmed until the history and the tool definitions fit together

#### Scenario: Re-routed turn fits the smaller window
- **WHEN** a turn moves mid-turn from a provider with a large window to one with a smaller window
- **THEN** the next request is fitted to the smaller window before it is sent

### Requirement: Oversized tool results are truncated with a notice
When one tool result is too large to fit, the agent SHALL truncate it and tell the model that it was truncated, rather than failing the turn.

#### Scenario: Huge tool result
- **WHEN** a tool returns a result larger than the remaining context budget
- **THEN** the model receives a truncated result with a notice that it was truncated

### Requirement: Requests that cannot fit fail clearly
When the protected content alone exceeds the window (system context, current message and current turn), the turn SHALL fail with a "context too long" message rather than sending an oversized request. Token counts are estimates, so when a provider still rejects a fitted request as too long, the agent SHALL retry once with a tighter budget before failing.

#### Scenario: Message alone too long
- **WHEN** the user's message alone exceeds the model's context window
- **THEN** the turn fails with a message suggesting a model with a larger context window or a shorter message

#### Scenario: Provider still reports context too long
- **WHEN** the provider rejects a fitted request with a "context too long" error
- **THEN** the agent retries once with a tighter budget
- **AND** if the provider rejects the retry too, the turn fails with the "context too long" message

### Requirement: Attachments count toward the context window
Images and extracted text SHALL count toward the request's size when it is fitted to the window of the model serving the turn. Attachments in older messages SHALL be dropped together with their message when older history is trimmed. The current message's images SHALL be kept like its text; when they can't fit, the turn stops before sending as the `chat-attachments` capability describes, instead of failing with "context too long".

#### Scenario: Images count toward the budget
- **WHEN** a conversation's text history fits the window, but the history plus the images in it does not
- **THEN** older messages, with their images, are left out of the request until it fits

#### Scenario: Current message's images are kept
- **WHEN** the history has to be trimmed and the current message has three images that fit the window
- **THEN** older messages are left out, and all three images of the current message are sent

### Requirement: Attached text that doesn't fit is truncated with a notice
When the text extracted from the current message's attachments doesn't fit the remaining window, the agent SHALL truncate it, tell the model that it was truncated, and show in the conversation how much of each file was read, rather than failing the turn.

#### Scenario: Long PDF with the on-device model
- **WHEN** the user attaches a 200-page PDF and the conversation's model is on-device
- **THEN** the model receives the start of the PDF's text with a notice that the rest was left out
- **AND** the conversation shows that only part of the PDF was read, and names a model with a larger window if one is available and allowed for this conversation

#### Scenario: Several files share the budget
- **WHEN** the user attaches two long text files that together don't fit
- **THEN** each file is truncated to a share of the remaining window, and both are named in the notice

### Requirement: Grouped tools count what can be open
When a request's tools come in groups the model opens, the tool definitions counted toward the context budget, and toward the room left for images, SHALL be the tools in no group, the largest grouped tool definitions up to the provider's tool maximum, and the provider's declared overhead for its openers and its reply choice.

#### Scenario: Grouped tools count what can be open
- **WHEN** an on-device request has a Calendar group and a Reminders group, with a tool maximum of 6
- **THEN** the budget counts the six largest grouped tool definitions and the overhead of two openers and the reply choice, not only the openers

### Requirement: Images and text from tools count toward the request
Images and text a tool returns SHALL count toward the request's size when it is fitted to the window of the model serving the turn. When a tool's images don't fit, the agent SHALL drop the images that don't fit, keep their text and context, and tell the model.

#### Scenario: Too many images from a note
- **WHEN** the on-device model reads a note that shows eight images and they don't fit in its window
- **THEN** the model gets, instead of the images, each one's file name, the note that shows it and the text read from it, before any text is cut
