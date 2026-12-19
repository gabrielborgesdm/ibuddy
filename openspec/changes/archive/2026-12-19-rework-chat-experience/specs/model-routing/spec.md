# Spec Delta

## MODIFIED Requirements

### Requirement: The user's default provider serves turns
Each turn SHALL use the model saved with its conversation, or, for a conversation with no saved model yet, the user's default provider. When no default has been chosen, it SHALL use the on-device provider. Turns started from Siri, the Action Button or Shortcuts SHALL use the default provider.

#### Scenario: Default provider is used
- **WHEN** the user's default provider is available
- **THEN** the turn is served by that provider

#### Scenario: No default chosen
- **WHEN** the user has never chosen a default provider
- **THEN** the turn is served by the on-device provider

#### Scenario: Conversation's chosen model is used
- **WHEN** the default provider is on-device and the conversation's chosen model is a ChatGPT model
- **THEN** the turn is served by ChatGPT with that model

### Requirement: The user can answer a stopped turn with the offered provider
Choosing the offered provider SHALL answer the same message with it, for that turn only, without sending the message again and without running again any tool that already ran. The warning SHALL stay in the conversation above the answer. The next turn SHALL use the conversation's model again. Retry SHALL answer the same message with the conversation's model as it is when Retry is tapped, including a model the user chose in the title menu after the turn stopped.

#### Scenario: Answer on-device after a stop
- **WHEN** a turn stopped because ChatGPT's plan limit is reached and the user taps Answer on-device
- **THEN** the on-device model answers the same message, and the conversation shows the warning followed by that answer

#### Scenario: Offered provider is used for one turn only
- **WHEN** the user answered a stopped turn on-device and then sends a new message
- **THEN** the new message goes to the conversation's model

#### Scenario: Tools already run are not run again
- **WHEN** a turn stopped after a reminder was added, and the user continues it on-device
- **THEN** the on-device model continues from the reminder's result, and the reminder is not added a second time

#### Scenario: Retry uses the same provider
- **WHEN** a turn stopped because ChatGPT couldn't be reached and the user taps Retry once the device is online
- **THEN** ChatGPT answers the same message

#### Scenario: Retry after choosing another model
- **WHEN** a turn stopped, the user chooses another model in the conversation's title menu, and then taps Retry
- **THEN** the newly chosen model answers the same message

## ADDED Requirements

### Requirement: A conversation keeps the model it started with
A conversation's model SHALL be the one chosen in its title menu or, if none was chosen, the user's default provider (for ChatGPT, with the ChatGPT model chosen in Settings), saved with the conversation when its first message is sent. Changing the default SHALL NOT change the model of a conversation that already has messages.

#### Scenario: Changing the default keeps a conversation's choice
- **WHEN** a conversation's model is on-device, whether chosen in its title menu or saved from the default when it started, and the user changes the default provider in Settings to ChatGPT
- **THEN** that conversation's next turn is still served on-device

#### Scenario: Conversations from before the update keep their model
- **WHEN** the app is updated, the default provider is on-device, an existing conversation has messages, and the user then changes the default provider to ChatGPT
- **THEN** that conversation's next turn is still served on-device

### Requirement: A one-turn offer of ChatGPT uses a model the user already chose
When a stopped turn offers Answer with ChatGPT, the answer SHALL use the conversation's saved ChatGPT model when the conversation's model is ChatGPT, and otherwise the ChatGPT model chosen in Settings. Answering with the offer SHALL NOT change the conversation's model.

#### Scenario: On-device conversation answered once with ChatGPT
- **WHEN** a conversation's model is on-device, a turn stops, and the user taps Answer with ChatGPT
- **THEN** the answer comes from the ChatGPT model chosen in Settings, its action row names that model, and the conversation's next turn is served on-device

### Requirement: Images route only to models that can read them
When the current message has images and the turn's model can't read them, or can't take that many images within its context window, the turn SHALL stop and offer the next available, allowed model that can. In the "Preferred, then on-device, then others" mode it SHALL instead move to that model on its own and say which model answered. A model that can't read or can't take the message's images SHALL never be offered for such a turn.

#### Scenario: Switching mode moves an image to a model that can read it
- **WHEN** the routing mode is "Preferred, then on-device, then others", the conversation's model can't read images, ChatGPT is signed in, and the user sends a photo
- **THEN** ChatGPT answers, and the answer indicates it came from ChatGPT

#### Scenario: Only models that can read images are offered
- **WHEN** the routing mode is "Only the preferred model", the turn has an image, ChatGPT is the conversation's model, and ChatGPT's plan limit is reached
- **THEN** the turn stops, and Answer on-device is offered only if the on-device model can read images and take as many as the message has

#### Scenario: Image in a conversation that stays on-device
- **WHEN** the conversation stays on-device, the on-device model can't read images, and the user sends a photo
- **THEN** the turn stops with a warning that the on-device model can't see images, with no offer, and nothing is sent to a cloud provider
