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
The ChatGPT provider SHALL NOT retry a failed request on its own. There are two exceptions. After a rejected access token is renewed, the provider SHALL send the request again once. When OpenAI refuses web search for the account or model, the provider SHALL send the request again once without web search. The turn scenarios here use the initial routing mode, "Only the preferred model".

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

### Requirement: ChatGPT reports the web pages an answer cites
When ChatGPT's answer cites web pages, the provider SHALL emit one citation event per cited page, carrying its URL and title, and SHALL leave the answer's text as OpenAI wrote it. A page cited more than once SHALL produce a single citation event.

#### Scenario: Cited pages are reported
- **WHEN** ChatGPT answers with text that cites two different web pages
- **THEN** the consumer receives two citation events, each with the page's URL and title
- **AND** the concatenated text fragments equal the answer as OpenAI wrote it

#### Scenario: Same page cited twice
- **WHEN** ChatGPT's answer cites the same URL in two places
- **THEN** the consumer receives one citation event for that URL

#### Scenario: Citation that isn't a web link
- **WHEN** a citation's URL isn't an `http` or `https` URL
- **THEN** no citation event is emitted for it

### Requirement: ChatGPT answers without search when OpenAI refuses it
When OpenAI refuses a request's tools as an unsupported capability while the request offers web search, the ChatGPT provider SHALL treat it as web search being refused for the account or the model, and SHALL send the same request once more without web search, before emitting any event. It SHALL then not offer web search with that model until the app restarts or a different account signs in.

#### Scenario: Web search refused for the account
- **WHEN** a request offers web search and OpenAI refuses its tools as an unsupported capability
- **THEN** the provider sends the request again without the web search tool, and the answer streams normally
- **AND** the next request with that model doesn't offer web search

#### Scenario: Request without search is refused too
- **WHEN** OpenAI refuses web search, and the request sent again without it fails as well
- **THEN** the provider fails with the error that second failure maps to, and sends nothing more

#### Scenario: Other unsupported capability isn't retried
- **WHEN** OpenAI refuses something other than the request's tools as an unsupported capability, or refuses the tools of a request that doesn't offer web search
- **THEN** the provider fails without sending the request again

#### Scenario: Another account gets web search again
- **WHEN** web search was refused for one account, and a different account signs in
- **THEN** the next ChatGPT request offers web search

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
