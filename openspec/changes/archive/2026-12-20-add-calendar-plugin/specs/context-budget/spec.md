# Spec Delta

## ADDED Requirements

### Requirement: Grouped tools count what can be open
When a request's tools come in groups the model opens, the tool definitions counted toward the context budget, and toward the room left for images, SHALL be the tools in no group, the largest grouped tool definitions up to the provider's tool maximum, and the provider's declared overhead for its openers and its reply choice.

#### Scenario: Grouped tools count what can be open
- **WHEN** an on-device request has a Calendar group and a Reminders group, with a tool maximum of 6
- **THEN** the budget counts the six largest grouped tool definitions and the overhead of two openers and the reply choice, not only the openers
