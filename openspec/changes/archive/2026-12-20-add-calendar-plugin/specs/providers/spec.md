# Spec Delta

## MODIFIED Requirements

### Requirement: Providers declare their capabilities
A provider SHALL declare its capabilities: streaming, tool calling, forced tool calls, tool groups opened on demand, vision input, web search, on-device execution, context window size, and knowledge cutoff date. The agent SHALL NOT ask a provider for a feature it does not declare.

#### Scenario: Tools are not sent to a provider without tool support
- **WHEN** a provider declares no tool-calling support
- **THEN** requests to that provider contain no tool definitions

#### Scenario: Context window is reported
- **WHEN** the agent asks a provider for its capabilities
- **THEN** it receives the provider's context window size in tokens

#### Scenario: Images are not sent to a provider without vision
- **WHEN** a provider declares no vision input and a request's history holds an image
- **THEN** the request to that provider contains no image data

#### Scenario: Web search is not asked of a provider without it
- **WHEN** the on-device provider, which declares no web search, serves a turn
- **THEN** its request does not ask for web search

#### Scenario: ChatGPT isn't asked to force a call or open plugins
- **WHEN** the ChatGPT provider, which declares neither forced tool calls nor tool groups, serves a turn that asks about the calendar
- **THEN** its request offers the tools directly, with no groups to open, and doesn't require a tool call

### Requirement: ChatGPT can search the web
Every request the ChatGPT provider sends SHALL offer OpenAI's web search tool, alongside the offered function tools, unless the request asks for no web search, and SHALL let the model decide whether to search. The provider SHALL declare web search support. When the model searches, the provider SHALL emit a web-search event when the search starts and when it finishes, in stream order, before any later text or tool call of that response.

#### Scenario: Request offers web search with the function tools
- **WHEN** a ChatGPT request offers the Reminders tools
- **THEN** OpenAI receives the Reminders functions and the web search tool in the same request
- **AND** the request doesn't force the model to use any tool

#### Scenario: Request without function tools still offers web search
- **WHEN** a ChatGPT request offers no function tools
- **THEN** OpenAI still receives the web search tool

#### Scenario: Search is reported before the answer
- **WHEN** ChatGPT searches the web and then answers
- **THEN** the consumer receives a search-started event, then a search-finished event, then the answer's text fragments, and the last event is a single finished event

#### Scenario: Search query is passed on when OpenAI gives it
- **WHEN** ChatGPT's search reports the query it searched for when the search finishes
- **THEN** the search-finished event carries that query

#### Scenario: Search followed by a function call in one response
- **WHEN** ChatGPT searches the web and then calls a function in the same response
- **THEN** the consumer receives the search events before the tool-call event

#### Scenario: Answer without a search
- **WHEN** ChatGPT answers without searching
- **THEN** the consumer receives no web-search event

#### Scenario: Search is cancelled
- **WHEN** the consumer cancels while ChatGPT is searching
- **THEN** the HTTP request is cancelled and the stream ends promptly with no further events

#### Scenario: Restricted content never reaches ChatGPT's search
- **WHEN** ChatGPT is the default provider and the turn contains content marked `cloudAllowed = false`
- **THEN** no request is sent to OpenAI, so no search runs

#### Scenario: A request that asks for no web search
- **WHEN** a ChatGPT request comes from a turn limited to set tools, such as one started from the calendar intent
- **THEN** OpenAI receives the offered functions and no web search tool

### Requirement: An on-device provider uses Apple's system model
The app SHALL include a provider backed by Apple's on-device system language model. It declares on-device execution and tool support, and it reports availability using the states above. Its instructions SHALL be the request's system message and, when the request has tool groups, one fixed line of the provider's own about opening them, and nothing else.

#### Scenario: On-device provider answers without network
- **WHEN** the device is offline and the on-device model is available
- **THEN** the on-device provider streams an answer to a prompt

#### Scenario: On-device provider calls an offered tool
- **WHEN** a request offers a tool and the prompt clearly requires it
- **THEN** the on-device provider emits a tool-call event for that tool

#### Scenario: On-device provider keeps who said what
- **WHEN** a request carries earlier user and assistant messages
- **THEN** the model session receives them as separate user turns and model turns, in their original order
- **AND** only the system message, and the provider's fixed line when the request has tool groups, is given to the model as instructions
- **AND** the newest user message is the prompt

#### Scenario: Tool results never become instructions
- **WHEN** a request carries earlier tool calls and their results
- **THEN** the model session receives them as tool-call and tool-output entries in the conversation, after the turn that made the call
- **AND** the instructions contain no tool output
- **AND** an assistant message that only made tool calls is kept

## ADDED Requirements

### Requirement: A request can require a tool call
A request to a provider that declares forced tool calls SHALL be able to ask that the model's first response after the user's message be a call to one of the tools it names. The on-device provider SHALL declare forced tool calls. It SHALL require that call only until a tool call follows the latest user message, and then SHALL let the model answer or call any offered tool, in the same response.

#### Scenario: The on-device model makes one required call
- **WHEN** a request to the on-device provider requires a call to `add_event`
- **THEN** the model's first response is a call to it, and after its result the model answers without being required to call again

### Requirement: A request can group its tools
A request to a provider that declares tool groups SHALL be able to group its tools, each group with an id, a name, a description and the names of its tools, and to ask that the first response be a choice. The on-device provider SHALL declare tool groups. The agent SHALL NOT send groups, or ask for a choice, to a provider that doesn't declare them, and SHALL NOT send groups with a required call.

#### Scenario: Groups only for a provider that declares them
- **WHEN** the agent builds a request for a provider that doesn't declare tool groups
- **THEN** the request has no groups and doesn't ask for a choice

### Requirement: The provider reads groups strictly
The on-device provider SHALL ignore a group's tool name that isn't one of the request's tools, SHALL keep a tool only in the first group that names it, SHALL treat a tool in no group as always open, SHALL treat a request that asks for a choice with no group left as one that doesn't, and SHALL offer no opener for a group whose tools it can't all offer.

#### Scenario: A group with a tool the provider can't offer
- **WHEN** a request has a Calendar group and the provider can't translate one of its tools for the model
- **THEN** no Calendar opener is offered, and the other groups' openers are

### Requirement: The on-device provider opens groups in steps
For a request with groups that asks for a choice, the on-device provider SHALL, in one response: require a call to an opener of a closed group, a tool of an open group, or replying without tools; after an opener, add that group's tools and still require a call; after a group's tool, allow every open group's tool and the remaining openers without requiring one; after replying, offer no tool.

#### Scenario: Open, call, answer
- **WHEN** a request to the on-device provider has a Calendar group and asks for a choice, and the model opens Calendar and calls `list_events`
- **THEN** after the result the model answers in the same response, without being required to call again

#### Scenario: Replying without tools
- **WHEN** a request to the on-device provider has tool groups and asks for a choice, and the model chooses to reply without tools
- **THEN** the consumer receives no tool-call event, and the response ends with the model's answer

### Requirement: Steps after a choice or without one
When one response holds several calls, a group's tool SHALL count first, then replying, then an opener, so that replying always ends the choice and the model writes its answer. A request with groups that doesn't ask for a choice SHALL start where a group's tool was called: open tools and openers allowed, no reply offered. A call to a tool of a group that isn't open SHALL be answered inside the provider as a tool that doesn't exist, and never reach the consumer.

#### Scenario: Opening and calling in one response
- **WHEN** the model's first response opens Calendar and calls `list_events`
- **THEN** the next step allows the open tools without requiring a call, and offers no reply

#### Scenario: Opening and replying in one response
- **WHEN** the model's first response opens Reminders and replies
- **THEN** the next step offers no tools and no reply, and the model writes its answer

#### Scenario: A closed group's tool is refused
- **WHEN** the model calls `add_reminder` while the Reminders group is closed
- **THEN** the consumer receives no tool-call event for it, and the model is told there is no such tool

### Requirement: The provider's openers are its own
A group SHALL start open only when the request's messages hold a call to one of its tools after the latest user message, and its opener SHALL be offered only when its tools fit within the provider's tool maximum next to the open tools. The consumer SHALL receive tool-call events only for the request's own tools. Opener names SHALL be model-safe and unique, and a request tool with a reserved name SHALL be dropped.

#### Scenario: An opener is never an event
- **WHEN** the model opens Calendar and Reminders and then calls `add_reminder`
- **THEN** the consumer receives one tool-call event, for `add_reminder`

#### Scenario: A group whose tool was called starts open
- **WHEN** a request continues a turn in which `list_events` was called after the user's message
- **THEN** the Calendar tools are offered without its opener

#### Scenario: Two groups with the same opener name
- **WHEN** a request has two groups whose ids end in `calendar`
- **THEN** their openers are `open_calendar` and `open_calendar_2`

#### Scenario: A request tool with a reserved name is dropped
- **WHEN** a request offers a tool named `reply`
- **THEN** the model is offered the provider's own `reply`, and a call to it never reaches the consumer

### Requirement: The on-device provider uses the model's real context size
The on-device provider SHALL use the context size the system model reports, and never less than 4,096 tokens. When the system model fails because the context size was exceeded, the provider SHALL fail with a "context too long" error.

#### Scenario: The reported context size is used
- **WHEN** the system model reports a context size of 8,192 tokens
- **THEN** the provider's context budget and image limit use 8,192 tokens

#### Scenario: A context error from the system model
- **WHEN** the system model throws its context-size-exceeded error
- **THEN** the provider fails with a "context too long" error
