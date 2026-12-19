# Spec Delta

## ADDED Requirements

### Requirement: A ChatGPT provider serves turns on the user's plan
The app SHALL include a provider that sends requests to OpenAI's Responses API with the signed-in user's ChatGPT plan. It SHALL stream text, translate offered tools to function calls and tool calls back, and report token usage when OpenAI gives it. It SHALL count as a cloud provider, and SHALL declare its knowledge cutoff as unknown.

#### Scenario: ChatGPT text streams
- **WHEN** ChatGPT answers a prompt with plain text over several stream events
- **THEN** the consumer receives text fragments whose concatenation is the full answer
- **AND** the last event is a single finished event carrying the usage OpenAI reported

#### Scenario: ChatGPT function call is assembled
- **WHEN** ChatGPT streams a function call whose arguments arrive in several fragments
- **THEN** the provider emits one tool-call event with the call's identifier, name and complete arguments as structured JSON

#### Scenario: Several function calls in one answer
- **WHEN** ChatGPT returns more than one function call in the same response
- **THEN** the provider emits one tool-call event per call, in the order OpenAI sent them
- **AND** the next request carries each call followed by its output, linked by the same call identifier, in that order

#### Scenario: Function results go back to ChatGPT
- **WHEN** a request carries an earlier ChatGPT function call and its result
- **THEN** OpenAI receives that call followed by its output, linked by the same call identifier, in their original order

#### Scenario: System message becomes the instructions
- **WHEN** a request starts with a system message
- **THEN** OpenAI receives it as the request's instructions, and the conversation it receives holds only user, assistant and tool items

#### Scenario: Malformed function arguments
- **WHEN** ChatGPT finishes a function call whose arguments aren't valid JSON
- **THEN** the provider fails with an "unknown" error and emits no tool-call event for it

#### Scenario: ChatGPT is unavailable when signed out
- **WHEN** no ChatGPT session is stored
- **THEN** the ChatGPT provider reports itself unavailable with the reason "signed out", without contacting OpenAI

#### Scenario: Restricted content never reaches ChatGPT
- **WHEN** the routing mode is "Only the preferred model", ChatGPT is the default provider, and the turn contains content marked `cloudAllowed = false`
- **THEN** no request is sent to OpenAI
- **AND** the turn stops with a warning that this content can't leave the device, and offers to answer on-device

### Requirement: ChatGPT failures map to typed provider errors
The ChatGPT provider SHALL map each failure to a typed provider error: plan limit reached to "usage limit reached", a session OpenAI refuses to "signed out", a plan without plan usage to "plan not eligible", an unknown model to "missing configuration", OpenAI down to "service unavailable", too many requests to "rate limited", an oversized request to "context too long", no connection to "network", and anything else to "unknown". Turn scenarios here use "Only the preferred model".

#### Scenario: Plan limit reached before the answer
- **WHEN** OpenAI answers that the plan's usage limit is reached, before any text
- **THEN** the provider fails with "unavailable: usage limit reached"
- **AND** the turn stops with a warning that ChatGPT's plan limit is reached, offering Manage usage and Answer on-device
- **AND** the on-device model is not asked

#### Scenario: Plan limit reached mid-answer
- **WHEN** the stream fails with a usage-limit error after some text has streamed
- **THEN** the stream ends with "unavailable: usage limit reached" and no finished event, and the streamed text stays

#### Scenario: Session rejected by OpenAI
- **WHEN** OpenAI rejects the access token as invalid, and renewing the session is refused or the renewed token is rejected too
- **THEN** the provider fails with "unavailable: signed out", and the stored session is deleted
- **AND** the turn stops with a warning to sign in again, offering Sign in and Answer on-device

#### Scenario: OpenAI is unavailable
- **WHEN** OpenAI answers 500, 502, 503 or 504, or says plan usage is temporarily unavailable
- **THEN** the provider fails with "unavailable: service unavailable"
- **AND** the turn stops with a warning that ChatGPT is unavailable, offering Retry and Answer on-device

#### Scenario: ChatGPT says the context is too long
- **WHEN** OpenAI rejects the request because it exceeds the model's context length
- **THEN** the provider fails with "context too long"

#### Scenario: ChatGPT while offline
- **WHEN** the device has no connection when a ChatGPT request starts
- **THEN** the provider fails with "network" before emitting any event
- **AND** the turn stops with a warning that ChatGPT can't be reached, offering Retry and Answer on-device

#### Scenario: ChatGPT stream is cancelled
- **WHEN** the consumer cancels while ChatGPT is streaming
- **THEN** the HTTP request is cancelled, and the stream ends promptly with no further events; if it ends with an error, the error is "cancelled"

### Requirement: The ChatGPT provider doesn't retry on its own
The ChatGPT provider SHALL NOT retry a failed request on its own. The one exception is a rejected access token: after the session is renewed, the provider SHALL send the request again once. The turn scenarios here use the initial routing mode, "Only the preferred model".

#### Scenario: ChatGPT rate limits a request
- **WHEN** OpenAI answers 429 without saying the plan's usage limit is reached
- **THEN** the provider fails with "rate limited" without retrying
- **AND** the turn stops with a warning that ChatGPT is busy, offering Retry and Answer on-device

## MODIFIED Requirements

### Requirement: Providers report availability before use
A provider SHALL report whether it can currently serve requests, and SHALL give a reason when it cannot. The reasons are: device not eligible, feature turned off by the user, model not ready yet, missing configuration, signed out, or plan not eligible. A provider MAY also fail a request as unavailable because the plan's usage limit is reached or the service is unavailable, without reporting it before use.

#### Scenario: On-device model is turned off
- **WHEN** Apple Intelligence is turned off on the device
- **THEN** the on-device provider reports itself unavailable with the reason "turned off by user"

#### Scenario: Device is not eligible
- **WHEN** the device does not support Apple Intelligence
- **THEN** the on-device provider reports itself unavailable with the reason "device not eligible"

#### Scenario: Model is still downloading
- **WHEN** the on-device model assets are not ready yet
- **THEN** the on-device provider reports itself unavailable with the reason "model not ready"

#### Scenario: Simulator uses the model of its host Mac
- **WHEN** the app runs in the iOS Simulator, which sends on-device requests to its host Mac's model
- **THEN** the on-device provider reports the availability the system gives for that model, as it does on a device

#### Scenario: Every unavailable reason has a message
- **WHEN** a provider is unavailable for any of the listed reasons, including usage limit reached and service unavailable
- **THEN** the reason has a localized message that says what the user can do about it
