# tool-routing Specification

## Purpose

Decides which plugins' tools are offered to the model for a request, so the prompt stays small enough for the on-device model while still giving it the tools it needs.

## Requirements

### Requirement: Only relevant plugins' tools are offered
For each request, the agent SHALL offer the tools of enabled plugins whose routing hints match the request, plus the core tools. Tools of disabled plugins SHALL never be offered.

#### Scenario: Matching plugin is offered
- **WHEN** the user asks "what's on my reminders list?" and the Reminders plugin is enabled
- **THEN** the Reminders tools are offered to the model

#### Scenario: Unrelated plugins are not offered
- **WHEN** the user's request matches none of a plugin's routing hints
- **THEN** that plugin's tools are not offered

#### Scenario: Disabled plugin is never offered
- **WHEN** the Reminders plugin is disabled and the user asks about reminders
- **THEN** no Reminders tools are offered

### Requirement: Follow-up turns keep tools that are in use
Plugins whose tools were used earlier in the conversation SHALL remain offered on follow-up turns, even when the follow-up doesn't match their hints.

#### Scenario: Follow-up without keywords
- **WHEN** the previous turn used a Reminders tool and the user says "and add milk too"
- **THEN** the Reminders tools are offered again

### Requirement: The tool count is capped per request
The number of offered tools SHALL stay within a per-provider maximum (smaller for on-device models). When there are too many, the plugins with the strongest match are kept.

#### Scenario: Too many matching plugins
- **WHEN** more tools match than the provider's maximum allows
- **THEN** only up to the maximum are offered, preferring the strongest matches
