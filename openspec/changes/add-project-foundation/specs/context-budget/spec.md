# Spec Delta

## Purpose

Keeps every request within the chosen model's context window, so long conversations and large tool results don't fail, and especially so they fit the small on-device window.

## ADDED Requirements

### Requirement: Requests fit the model's context window
Before each model call, the agent SHALL make sure the request fits the provider's context window. It SHALL always keep the system context, the current user message, and the tool calls and results of the current turn. Older history is dropped first, oldest message first.

#### Scenario: Long history is trimmed oldest-first
- **WHEN** a conversation's history exceeds the model's context window
- **THEN** the oldest messages are left out of the request until it fits
- **AND** the current user message is always included

#### Scenario: Current turn is never trimmed
- **WHEN** trimming is needed during a turn with tool calls
- **THEN** the current turn's tool calls and results are kept

### Requirement: Oversized tool results are truncated with a notice
When one tool result is too large to fit, the agent SHALL truncate it and tell the model that it was truncated, rather than failing the turn.

#### Scenario: Huge tool result
- **WHEN** a tool returns a result larger than the remaining context budget
- **THEN** the model receives a truncated result with a notice that it was truncated

### Requirement: Requests that cannot fit fail clearly
When the protected content alone exceeds the window (system context, current message and current turn), the turn SHALL fail with a "context too long" message rather than sending an oversized request.

#### Scenario: Message alone too long
- **WHEN** the user's message alone exceeds the model's context window
- **THEN** the turn fails with a message suggesting a model with a larger context window or a shorter message
