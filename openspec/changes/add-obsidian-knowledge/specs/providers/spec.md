# Spec Delta

## ADDED Requirements

### Requirement: Images a tool returns reach the model that answers
When a tool result carries images and the provider declares vision input, the ChatGPT provider SHALL send them in the tool's output, and the on-device provider SHALL give them to the model in a follow-up request in the same session, because its model doesn't see images inside a tool result. A provider without vision input SHALL receive only the tool's text.

#### Scenario: On-device model reads a tool's image
- **WHEN** the on-device model, which can read images, calls a tool that returns a screenshot holding a booking code
- **THEN** the answer gives the booking code from the screenshot

#### Scenario: ChatGPT reads a tool's image
- **WHEN** ChatGPT calls a tool that returns a screenshot holding a booking code, with the vault allowed for ChatGPT
- **THEN** the request carries the image in the tool's output and the answer gives the booking code

#### Scenario: Model without vision
- **WHEN** a model that can't read images calls a tool that returns an image
- **THEN** it receives the image's file name, the note that shows it and the text read from it, and the turn goes on with the same model
