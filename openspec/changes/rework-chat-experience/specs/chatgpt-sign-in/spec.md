# Spec Delta

## MODIFIED Requirements

### Requirement: The user picks a ChatGPT model
When signed in, Settings SHALL list the models the account can use and let the user pick one. The first sign-in with an account SHALL pick a default from that list. The model picked in Settings SHALL be the one new conversations save when they start on ChatGPT, and the one a one-turn offer of ChatGPT uses outside ChatGPT conversations; a conversation that already saved a model SHALL keep it.

#### Scenario: Pick a model
- **WHEN** the user picks a different ChatGPT model in Settings
- **THEN** the next ChatGPT turn that doesn't name a model, such as the first turn of a new conversation, uses that model

#### Scenario: Picking in Settings keeps a conversation's model
- **WHEN** a conversation saved one ChatGPT model and the user picks a different ChatGPT model in Settings
- **THEN** that conversation's next turn still uses its saved model, and a conversation started afterwards uses the newly picked one

### Requirement: The model list stays current
The model list SHALL be read after each sign-in, once after each launch while signed in, and each time Settings → Providers opens. If OpenAI rejects a model in a turn, IBuddy SHALL reread the list, select its default for Settings, keep the conversation's model, and stop the turn saying the model is gone, offering Retry and the next available provider. While no model can be chosen, ChatGPT SHALL be unavailable because of missing configuration. The turn scenarios here use the initial routing mode.

#### Scenario: Chosen model is no longer offered
- **WHEN** the saved model no longer appears in the account's model list
- **THEN** Settings selects the default model from the list and says the previous one is no longer available

#### Scenario: Chosen model is rejected during a turn
- **WHEN** a ChatGPT turn starts and OpenAI rejects the chosen model as unknown
- **THEN** the model list is read again and its default is selected
- **AND** the turn stops with a warning that the model is no longer available, offering Retry and Answer on-device

#### Scenario: A conversation keeps a model OpenAI rejects
- **WHEN** a conversation's saved ChatGPT model is still in the cached list but OpenAI rejects it as unknown during a turn
- **THEN** the conversation's model is not changed, its title shows "No longer offered", and the warning points to the model menu at the top of the conversation
- **AND** choosing another model there and tapping Retry answers the message with it

#### Scenario: Model list can't be read after sign-in
- **WHEN** sign-in succeeds but the model list can't be read, and no model was chosen before
- **THEN** the session is kept, and ChatGPT is unavailable with a reason that says to open Settings
- **AND** the list is read again the next time Settings → Providers opens or IBuddy launches
