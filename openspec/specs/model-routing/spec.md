# model-routing Specification

## Purpose

Decides which model provider serves each turn: it follows the user's preference, stops and offers another provider when that one can't serve (falling back on its own only in the "Preferred, then on-device, then others" mode), and never sends restricted data to the cloud.

## Requirements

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

### Requirement: Routing falls back when the chosen provider cannot serve
In the "Preferred, then on-device, then others" mode, when the chosen provider is unavailable, or fails with a network or availability error before any output, the turn SHALL be retried once on the next available, allowed provider, and the user SHALL be told which provider answered. In every mode, when no provider is available, the turn SHALL stop with a warning that says why each provider can't serve and how to fix it, with no offer.

#### Scenario: Cloud fails, on-device answers
- **WHEN** the routing mode is "Preferred, then on-device, then others", the default provider is a cloud provider, and the device is offline
- **THEN** the turn is served by the on-device provider
- **AND** the answer indicates it came from the on-device model

#### Scenario: No provider can serve
- **WHEN** no configured provider is available
- **THEN** the turn stops with a warning that explains why each provider is unavailable and how to fix it, with no offer
- **AND** once one of them is fixed, Retry answers the same message

### Requirement: The on-device-only mode never uses the cloud
When the routing mode is "on-device only", turns SHALL only be served on-device, even when that provider is unavailable. In that case the turn stops with no offer instead of falling back to the cloud.

#### Scenario: On-device only with model unavailable
- **WHEN** the mode is "on-device only" and the on-device model is unavailable
- **THEN** the turn stops with the unavailability reason and its fix, with no offer
- **AND** no cloud provider is contacted

### Requirement: Restricted data forces on-device routing
When any content in the turn is marked `cloudAllowed = false`, from any source and also mid-turn, the turn SHALL only be served by an on-device provider. A cloud turn SHALL stop before that content is sent, warn that it can't leave the device, and offer the on-device provider. In the "Preferred, then on-device, then others" mode it SHALL instead continue on-device and say so. With no on-device provider available, the turn SHALL stop with no offer rather than send that content to the cloud.

#### Scenario: Restricted context with a cloud default
- **WHEN** the routing mode is "Only the preferred model", the default provider is ChatGPT, and the turn's context contains content marked `cloudAllowed = false` before any request is made
- **THEN** no request is sent to OpenAI
- **AND** the turn stops with a warning that this content can't leave the device, offering Answer on-device

#### Scenario: Restricted tool result arrives mid-turn
- **WHEN** the routing mode is "Only the preferred model", a cloud provider is serving a turn, and a tool returns a result marked `cloudAllowed = false`
- **THEN** that result is never sent to the cloud provider
- **AND** the turn stops with a warning that the result can't leave the device, offering Answer on-device

#### Scenario: Restricted tool result in the switching mode
- **WHEN** the routing mode is "Preferred, then on-device, then others", a cloud provider is serving a turn, and a tool returns a result marked `cloudAllowed = false`
- **THEN** that result is never sent to the cloud provider
- **AND** the turn continues on the on-device provider, and the answer indicates it came from the on-device model
- **AND** later turns in that conversation stay on-device, and the conversation shows why

#### Scenario: Restricted data with no on-device model
- **WHEN** the turn contains content marked `cloudAllowed = false` and the on-device provider is unavailable
- **THEN** the turn stops with a warning that the data can't leave the device, with no offer

### Requirement: The initial routing mode stops instead of switching
Until the user picks a routing mode, it SHALL be "Only the preferred model", and Settings SHALL list it first. The switching mode, "Preferred, then on-device, then others", SHALL be used only when the user picks it. A routing mode the user picked SHALL be kept.

#### Scenario: New users start with the preferred model only
- **WHEN** the user has never picked a routing mode
- **THEN** Settings shows "Only the preferred model" selected, listed first
- **AND** a turn whose provider can't serve it stops instead of switching

### Requirement: A turn stops when its provider can't serve it
When the provider chosen for a turn can't serve it, because it is unavailable, unreachable, rate limited or out of plan usage, before or during its answer, the turn SHALL stop, except as "Routing falls back when the chosen provider cannot serve" allows. No other provider SHALL be contacted. The chat SHALL show a warning that names the provider, the reason and the fix, and SHALL offer the next available, allowed provider when there is one.

#### Scenario: Offline cloud default stops the turn
- **WHEN** the routing mode is "Only the preferred model", the default provider is ChatGPT, and the device is offline
- **THEN** the turn stops with a warning that ChatGPT can't be reached, offering Retry and Answer on-device
- **AND** the on-device model is not asked

#### Scenario: Unavailable on-device model offers ChatGPT
- **WHEN** the routing mode is "Only the preferred model", no default provider is chosen, Apple Intelligence is turned off, and the user is signed in to ChatGPT
- **THEN** the turn stops with a warning that the on-device model is turned off, offering Answer with ChatGPT
- **AND** nothing is sent to OpenAI

#### Scenario: Failure mid-answer keeps the streamed text
- **WHEN** the turn's provider fails after some text has streamed, in any routing mode
- **THEN** the streamed text stays, followed by the warning and its offer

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

### Requirement: The warning's fix can lead to the answer
Signing in from the warning SHALL answer the stopped turn with ChatGPT once sign-in succeeds and, after a first sign-in with that account, once the user taps Continue on the welcome sheet. After the user opens Manage usage from the warning, the warning SHALL offer Retry.

#### Scenario: Signing in from the warning answers with ChatGPT
- **WHEN** a turn stopped because the user is signed out of ChatGPT, and the user taps Sign in on the warning, signs in, and taps Continue on the welcome sheet if it is shown
- **THEN** ChatGPT answers the same message

#### Scenario: Retry after managing usage
- **WHEN** a turn stopped because ChatGPT's plan limit is reached, and the user opens Manage usage from the warning and comes back
- **THEN** the warning offers Retry, and tapping it asks ChatGPT to answer the same message

### Requirement: A stopped turn's actions last until the conversation moves on
A stopped turn's warning SHALL keep its actions only until the user sends another message in that conversation. After that, the warning SHALL stay as a note without actions. A resumed turn that stops again SHALL update the same warning with the new reason and offers.

#### Scenario: A new message retires the warning's actions
- **WHEN** a turn stopped and the user sends another message in the same conversation without using the warning
- **THEN** the warning stays as a note without actions, and the stopped message is not answered later

#### Scenario: Retry that stops again
- **WHEN** the user taps Retry on a stopped turn and it stops again
- **THEN** the conversation shows one warning for that turn, with the new reason and offers

### Requirement: A conversation with restricted data stays on-device once the user chooses it
When the user answers on-device a turn that stopped because its data can't leave the device, every later turn in that conversation SHALL be served on-device without warning again, and the conversation SHALL show that it stays on-device and why. In the "Preferred, then on-device, then others" mode, the first move on-device for restricted data SHALL do the same. Other conversations SHALL keep using the default provider.

#### Scenario: Later turns stay on-device after the user chooses it
- **WHEN** the routing mode is "Only the preferred model", ChatGPT is the default provider, a turn stopped because its data can't leave the device, the user tapped Answer on-device, and then sends another message in that conversation
- **THEN** the on-device model answers it with no warning, and nothing is sent to OpenAI
- **AND** the conversation shows that it stays on-device because it has data that can't leave the device

#### Scenario: A new conversation uses the default provider again
- **WHEN** a conversation stays on-device, and the user starts a new conversation with ChatGPT as the default provider
- **THEN** messages in the new conversation go to ChatGPT

#### Scenario: Sending without choosing asks again
- **WHEN** a turn stopped because its data can't leave the device, and the user sends another message in that conversation without using the warning
- **THEN** nothing is sent to OpenAI, and the new turn stops with the same warning, offering Answer on-device

### Requirement: Intents say why a turn stopped
When a turn started from Siri, the Action Button or Shortcuts stops, IBuddy SHALL say why and that the user can open IBuddy to choose what to do. Opening IBuddy SHALL show the conversation with the warning and its offers.

#### Scenario: Siri reports a reached plan limit
- **WHEN** the user asks IBuddy through Siri and ChatGPT's plan limit is reached
- **THEN** Siri says ChatGPT's plan limit is reached and the request can be finished in IBuddy
- **AND** opening IBuddy shows the conversation with the warning, Manage usage and Answer on-device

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

### Requirement: Images from a tool never move the turn
Images a tool returns SHALL NOT stop the turn or move it to another model. A model that can't read them SHALL get their text and context instead.

#### Scenario: Text-only model reads a note with a photo
- **WHEN** the turn's model can't read images and it reads a note that shows a photo
- **THEN** the turn continues with the same model, which gets the photo's file name and text
