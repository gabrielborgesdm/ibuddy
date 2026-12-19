# providers Specification

## Purpose

Defines what every model provider must do, so the agent can work with any on-device, local or cloud model through one consistent contract. Also defines the on-device Apple provider.

## Requirements

### Requirement: Providers stream responses as ordered events
A provider SHALL deliver a response as an ordered stream of events: text fragments, tool-call requests, and exactly one final "finished" event carrying token usage when known. No event SHALL follow the finished event.

#### Scenario: Text response streams in fragments
- **WHEN** a provider answers a prompt with plain text
- **THEN** the consumer receives one or more text fragments whose concatenation is the full answer
- **AND** the last event is a single finished event

#### Scenario: Tool call is emitted as a structured request
- **WHEN** the model decides to call a tool offered in the request
- **THEN** the provider emits a tool-call event with the tool name, a call identifier, and arguments as structured JSON
- **AND** the arguments conform to the tool's declared parameter schema

#### Scenario: Tool results continue the conversation
- **WHEN** the request includes a previous tool call and its result
- **THEN** the provider continues the response using that result

### Requirement: Providers declare their capabilities
A provider SHALL declare its capabilities: streaming, tool calling, vision input, on-device execution, context window size, and knowledge cutoff date. The agent SHALL NOT ask a provider for a feature it does not declare.

#### Scenario: Tools are not sent to a provider without tool support
- **WHEN** a provider declares no tool-calling support
- **THEN** requests to that provider contain no tool definitions

#### Scenario: Context window is reported
- **WHEN** the agent asks a provider for its capabilities
- **THEN** it receives the provider's context window size in tokens

#### Scenario: Images are not sent to a provider without vision
- **WHEN** a provider declares no vision input and a request's history holds an image
- **THEN** the request to that provider contains no image data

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

### Requirement: Provider errors are typed and user-presentable
A provider SHALL fail with a typed error (unavailable, rate limited, context too long, cancelled, network, or unknown), and every error SHALL carry a localized message the user can understand.

#### Scenario: Context exceeds the model window
- **WHEN** a request is larger than the provider's context window
- **THEN** the provider fails with a "context too long" error and a user-presentable message

#### Scenario: Request is cancelled mid-stream
- **WHEN** the consumer cancels while a response is streaming
- **THEN** the stream ends promptly with a "cancelled" error and no further events

### Requirement: An on-device provider uses Apple's system model
The app SHALL include a provider backed by Apple's on-device system language model. It declares on-device execution and tool support, and it reports availability using the states above.

#### Scenario: On-device provider answers without network
- **WHEN** the device is offline and the on-device model is available
- **THEN** the on-device provider streams an answer to a prompt

#### Scenario: On-device provider calls an offered tool
- **WHEN** a request offers a tool and the prompt clearly requires it
- **THEN** the on-device provider emits a tool-call event for that tool

#### Scenario: On-device provider keeps who said what
- **WHEN** a request carries earlier user and assistant messages
- **THEN** the model session receives them as separate user turns and model turns, in their original order
- **AND** only the system message is given to the model as instructions
- **AND** the newest user message is the prompt

#### Scenario: Tool results never become instructions
- **WHEN** a request carries earlier tool calls and their results
- **THEN** the model session receives them as tool-call and tool-output entries in the conversation, after the turn that made the call
- **AND** the instructions contain no tool output
- **AND** an assistant message that only made tool calls is kept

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

### Requirement: ChatGPT receives images as image input
The ChatGPT provider SHALL declare vision input, and SHALL send each image in a user message as image input in that message, in order with its text. It SHALL NOT send any other file content than extracted text.

#### Scenario: ChatGPT receives an attached image
- **WHEN** a request's user message has the text "what's in this screenshot?" and one image
- **THEN** OpenAI receives that user message with the text and the image as image input, in the same message

#### Scenario: ChatGPT receives extracted document text
- **WHEN** a request's user message has a PDF attachment
- **THEN** OpenAI receives the PDF's extracted text, labelled as untrusted data with the file's name, and not the PDF file itself

### Requirement: The on-device provider uses images when the system model can
The on-device provider SHALL declare vision input only when the system model reports that it can read images, and SHALL then pass the message's images to it. Otherwise it SHALL declare no vision input.

#### Scenario: On-device model with vision
- **WHEN** the system model reports that it can read images, and a request's user message has an image
- **THEN** the on-device provider declares vision input and the system model receives the image with the message

#### Scenario: On-device model without vision
- **WHEN** the system model doesn't report that it can read images
- **THEN** the on-device provider declares no vision input

### Requirement: A request can name the model for its turn
A request MAY name the model a provider should use for the turn. A provider with several models SHALL use the named model when it offers it, and SHALL fail as "model not offered" when it doesn't. A request that names no model SHALL use the provider's default model. A provider SHALL report the context window of the model a request names, when it knows it, so the request is fitted to that model.

#### Scenario: Named ChatGPT model is used
- **WHEN** the user's ChatGPT default model is one model and a request names another model the account offers
- **THEN** OpenAI receives the request with the named model

#### Scenario: Named model is not offered
- **WHEN** a request names a ChatGPT model that the account no longer offers
- **THEN** the provider fails as "model not offered" without streaming an answer

#### Scenario: Context window follows the named model
- **WHEN** the ChatGPT model chosen in Settings has a smaller context window than the model a conversation uses, and the account's model list reports both
- **THEN** that conversation's requests are fitted to its own model's window, not to the Settings model's

### Requirement: Providers read attachments only from the request
A provider SHALL receive attachment content (image data and extracted text) in the request itself, and SHALL NOT read attachment files.

#### Scenario: Image request needs no file
- **WHEN** a request's user message carries an image's data and the attachment's stored file is not readable by the provider
- **THEN** the provider still sends the image to its model
