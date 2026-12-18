# context-budget Specification

## Purpose

Keeps every request within the chosen model's context window, so long conversations and large tool results don't fail, and especially so they fit the small on-device window.

## Requirements

### Requirement: Requests fit the model's context window
Before each model call, the agent SHALL make sure the whole request fits the provider's context window, counting the offered tool definitions as part of the request. It SHALL always keep the system context, the current user message, and the tool calls and results of the current turn. Older history is dropped first, oldest message first. When the turn moves to a different provider, the request SHALL be fitted again to the new provider's window before it is sent.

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
