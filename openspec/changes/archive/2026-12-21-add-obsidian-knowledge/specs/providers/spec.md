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

### Requirement: The on-device provider reports a safety decline as a stop
When the system model's safety filter declines a request, or the model refuses it, the on-device provider SHALL fail with a typed "declined" error, not an unknown one. The turn SHALL stop with a warning that says so, offers the next available, allowed model that can read the turn's images, and has no Retry, because the same conversation is declined again.

#### Scenario: The system model declines a request
- **WHEN** the system model throws a guardrail violation or a refusal
- **THEN** the on-device provider fails with the declined error, and its message is not "Something went wrong"

#### Scenario: A declined turn offers another model
- **WHEN** the on-device model declines a turn, ChatGPT is available, and the turn's data may go to the cloud
- **THEN** the turn stops with the declined warning, the warning offers to answer with ChatGPT, and nothing is sent to ChatGPT until the user chooses it

#### Scenario: A declined turn respects data and images
- **WHEN** the on-device model declines a turn whose data must stay on the device, or whose message has images (the user's, or ones a tool returned) and the other models can't read images
- **THEN** the warning offers no cloud model and no model that can't read the images, and a turn that read private notes offers no cloud model even when the vault isn't registered

#### Scenario: The declined warning says what happened
- **WHEN** the on-device model declines a turn
- **THEN** the warning says "The on-device model declined this. Apple's safety filter blocks some requests.", and when the turn had photos it adds "A new chat starts without the photo."

#### Scenario: A cloud offer says what it sends
- **WHEN** the declined warning offers to answer with ChatGPT
- **THEN** a line under the button says "Sends this conversation, including photos and notes, to ChatGPT (OpenAI).", and a model that stays on the device has no such line

#### Scenario: A declined warning with nothing to offer starts a new chat
- **WHEN** the on-device model declines a turn and no other model can be offered
- **THEN** the warning's one button is New Chat, which starts a new conversation, and it has no Retry
