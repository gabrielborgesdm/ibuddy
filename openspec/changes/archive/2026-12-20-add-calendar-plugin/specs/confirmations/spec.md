# Spec Delta

## ADDED Requirements

### Requirement: Destructive confirmations are marked
A confirmation for a tool with effect `destructive` SHALL look different from one for a `write`, in the app and in Siri: its approve button SHALL say "Delete" in the system's destructive style. A confirmation for any other effect SHALL keep the usual approve button.

#### Scenario: A delete confirmation is marked
- **WHEN** the model calls a `destructive` tool in the app
- **THEN** the confirmation's approve button says "Delete" in the destructive style, and no "always allow" is offered

#### Scenario: A write confirmation is not marked
- **WHEN** the model calls a `write` tool in the app
- **THEN** the confirmation's approve button is the usual one, not the destructive one

#### Scenario: A delete confirmation in Siri is marked
- **WHEN** an "Ask IBuddy" turn from Siri calls a `destructive` tool
- **THEN** Siri's confirmation offers "Delete" as a destructive action instead of "Continue"

### Requirement: A long confirmation stays usable at every text size
The whole confirmation, its reason line and its buttons SHALL be reachable at every text size, scrolling when they don't fit.

#### Scenario: A long confirmation at the largest text size
- **WHEN** a confirmation with a long summary and the reason line is shown at the largest accessibility text size
- **THEN** the user can scroll to read all of it and reach both buttons
