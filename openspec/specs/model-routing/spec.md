# model-routing Specification

## Purpose

Decides which model provider serves each turn: it follows the user's preference, falls back when a provider can't serve, and never sends restricted data to the cloud.

## Requirements

### Requirement: The user's default provider serves turns
Each turn SHALL use the user's default provider. When no default has been chosen, it SHALL use the on-device provider.

#### Scenario: Default provider is used
- **WHEN** the user's default provider is available
- **THEN** the turn is served by that provider

#### Scenario: No default chosen
- **WHEN** the user has never chosen a default provider
- **THEN** the turn is served by the on-device provider

### Requirement: Routing falls back when the chosen provider cannot serve
When the chosen provider is unavailable, or fails with a network or availability error before producing output, the turn SHALL be retried once on the next configured provider that is available and allowed. The user SHALL be told which provider answered.

#### Scenario: Cloud fails, on-device answers
- **WHEN** the default provider is a cloud provider and the device is offline
- **THEN** the turn is served by the on-device provider
- **AND** the answer indicates it came from the on-device model

#### Scenario: No provider can serve
- **WHEN** no configured provider is available
- **THEN** the turn fails with a message explaining why each provider is unavailable and how to fix it

### Requirement: The on-device-only mode never uses the cloud
When the routing mode is "on-device only", turns SHALL only be served on-device, even when that provider is unavailable. In that case the turn fails instead of falling back to the cloud.

#### Scenario: On-device only with model unavailable
- **WHEN** the mode is "on-device only" and the on-device model is unavailable
- **THEN** the turn fails with the unavailability reason and no cloud provider is contacted

### Requirement: Restricted data forces on-device routing
When any content in the turn is marked `cloudAllowed = false`, the turn SHALL only be served by an on-device provider. This applies to content from a plugin, a project, a knowledge source, a tool result or the conversation's history, and also to content that arrives mid-turn. If no on-device provider is available, the turn SHALL fail rather than send that content to the cloud.

#### Scenario: Restricted tool result arrives mid-turn
- **WHEN** a cloud provider is serving a turn and a tool returns a result marked `cloudAllowed = false`
- **THEN** that result is never sent to the cloud provider
- **AND** the turn continues on the on-device provider

#### Scenario: Restricted data with no on-device model
- **WHEN** the turn contains content marked `cloudAllowed = false` and the on-device provider is unavailable
- **THEN** the turn fails with a message that the data can't leave the device
