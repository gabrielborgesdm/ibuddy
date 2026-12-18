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

### Requirement: Providers report availability before use
A provider SHALL report whether it can currently serve requests, and SHALL give a reason when it cannot. The reasons are: device not eligible, feature turned off by the user, model not ready yet, or missing configuration.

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
