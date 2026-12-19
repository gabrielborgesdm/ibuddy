# Spec Delta

## MODIFIED Requirements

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

## ADDED Requirements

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
