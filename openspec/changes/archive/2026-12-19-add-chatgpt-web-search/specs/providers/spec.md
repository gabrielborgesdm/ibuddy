# Spec Delta

## MODIFIED Requirements

### Requirement: Providers declare their capabilities
A provider SHALL declare its capabilities: streaming, tool calling, vision input, web search, on-device execution, context window size, and knowledge cutoff date. The agent SHALL NOT ask a provider for a feature it does not declare.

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

### Requirement: The ChatGPT provider doesn't retry on its own
The ChatGPT provider SHALL NOT retry a failed request on its own. There are two exceptions. After a rejected access token is renewed, the provider SHALL send the request again once. When OpenAI refuses web search for the account or model, the provider SHALL send the request again once without web search. The turn scenarios here use the initial routing mode, "Only the preferred model".

#### Scenario: ChatGPT rate limits a request
- **WHEN** OpenAI answers 429 without saying the plan's usage limit is reached
- **THEN** the provider fails with "rate limited" without retrying
- **AND** the turn stops with a warning that ChatGPT is busy, offering Retry and Answer on-device

## ADDED Requirements

### Requirement: ChatGPT can search the web
Every request the ChatGPT provider sends SHALL offer OpenAI's web search tool, alongside the offered function tools, and SHALL let the model decide whether to search. The provider SHALL declare web search support. When the model searches, the provider SHALL emit a web-search event when the search starts and when it finishes, in stream order, before any later text or tool call of that response.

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
