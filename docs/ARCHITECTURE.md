# Architecture

This doc describes **how IBuddy is built and why**. Decisions are recorded in [decisions/](decisions/). Behavior is specified in `openspec/specs/`.

## 1. Layers and modules

All logic lives in local Swift packages. The app target is a thin **composition root**.

```
App (+ intents, PluginCatalog, AppEnvironment)
  └─► IBuddyUI ──► IBuddyAgent ──┬──► IBuddyProviders ─────────────► IBuddyCore
                                 ├──► IBuddyServices ──► IBuddyPluginSDK ──► IBuddyCore
                                 └──► IBuddyPluginSDK                  └──► IBuddyDesignSystem
Widgets, ShareExtension ──► IBuddyCore + IBuddyServices only
Packages/IBuddyPlugins/* ──► IBuddyPluginSDK only
```

| Module | Responsibility | May import |
|---|---|---|
| `IBuddyCore` | Domain types and **ports**: messages, `JSONValue`, `JSONSchema`, `InputAttachment`, `LLMProvider`, errors | Foundation, UniformTypeIdentifiers |
| `IBuddyDesignSystem` | Tokens and shared SwiftUI components | SwiftUI |
| `IBuddyPluginSDK` | Plugin, tool, capability and service protocols, and the retrieval types and protocols (`KnowledgeIndex`, `FileAccess`, `SourceConnector`). Semver, re-exports Core and DesignSystem | Core, DesignSystem |
| `IBuddyProviders` | `LLMProvider` adapters | Core, FoundationModels |
| `IBuddyServices` | Secrets, storage, file access, permissions, preferences, memory, projects, attachments, accounts, the concrete `PluginContext` | Core, PluginSDK, Apple frameworks (no UI) |
| `IBuddyAgent` | Orchestrator, tool and model routing, context budget, confirmations, attachment ingestion | Core, PluginSDK, Providers, Services. **No SwiftUI or UIKit** |
| `IBuddyUI` | Chat, Quick Ask, Settings, attachment host | Agent, PluginSDK, DesignSystem, Services. **No Providers** |
| `IBuddyTestSupport` | Fakes, contract suites, the `.spec(...)` trait | Core, PluginSDK, Testing |

**Enforcement:** SwiftPM target dependencies turn most violations into compile errors. `scripts/check-architecture.swift` catches the rest (forbidden Apple frameworks per layer, plugin imports) in pre-commit hooks and in CI.

### Design principles

- **Ports and adapters.** The domain declares protocols, and providers, plugins and services implement them. Dependencies point inward.
- **One composition root.** `App/AppEnvironment.swift` builds the object graph. Dependencies are passed in through initializers, and views get them through SwiftUI `Environment`. **No singletons and no global state.**
- **Thin views.** Screen state lives in `@Observable` models. Views contain no business logic or I/O.
- **Swift 6 strict concurrency.** Shared mutable state lives in actors, and public types are `Sendable`. Cancellation works end to end.
- **Typed errors per module.** Each error carries a user-facing message key.

## 2. Process and data boundaries

- **App Group** container: the SwiftData store, attachment copies, and plugin storage, and the retrieval indexes (one SQLite file per plugin). **Keychain access group**: secrets. The app, Widgets and ShareExtension can all reach both.
- **`AskIBuddyIntent` lives only in the app target**, so it runs in the app's process (launched in the background). Extensions never run the model, because of their memory limits. `OpenQuickAskIntent` is shared with the Widgets target for the Control Center / Action Button control.
- **Intent time budget.** If a run passes its soft deadline (20 s), the intent returns a partial answer plus "continue in IBuddy". `HandoffCoordinator` then carries the turn on in the app under a background-task assertion. The result arrives as a local notification, and so does a confirmation the turn is waiting for. If the system takes the time back, the turn stops where it is, and opening the conversation offers "Continue", which resumes without repeating completed tools. Time spent waiting for the user never counts toward the budget.
- **Permissions from an intent** are requested in place, with a 10 s wait. If the prompt can't be shown or isn't answered, the intent offers "Continue in IBuddy" with the link `ibuddy://conversation/<id>?access=<permission>`. The app then asks for the permission and answers the original message again.
- **Audio from intents** goes through `AudioPlaybackIntent`, and the app has the audio background mode.
- **Location from Siri** uses "when in use" authorization together with `CLServiceSession`.
- **Share Extension** only copies items into the App Group inbox, then hands off to the app.
- **Data model, fixed from day one:** `Project` (with a seeded "General" project), `Conversation(projectID)`, `Message`, `MessageAttachment`.

## 3. Extension points

### 3.1 Model providers

```swift
protocol LLMProvider: Sendable {
    var id: ProviderID { get }
    var capabilities: ProviderCapabilities { get } // streaming, tools, vision, webSearch, onDevice,
                                                   // contextWindow, knowledgeCutoff
    func availability() async -> ProviderAvailability
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error>
}
// ChatEvent: .text(String) | .toolCall(ToolCall) | .webSearch(WebSearchActivity) | .citation(WebCitation)
//            | .finished(Usage?)
```

Each provider translates the shared tool format into its own:
- Foundation Models: `DynamicGenerationSchema`;
- ChatGPT (the user's plan, through the Responses API): `function_call` and `function_call_output` items;
- Anthropic: `tool_use`.

The future self-hostable proxy is just another provider.

**ChatGPT.** `ChatGPTProvider` (Providers) streams `POST /v1/responses` with `store: false` and maps what OpenAI says to typed `ProviderError`s through `ChatGPTErrorMapping`. It knows nothing about sign-in: it gets an `AccessTokenSource` (Core) that hands it a valid token, renews it once after a rejection, says why there is no session and ends a session OpenAI refused. `ChatGPTAccount` (Services) is the actor that implements it: OAuth code with PKCE and OIDC against `auth.openai.com`, a loopback listener for the redirect, renewal, the model list, and sign-out with revocation. Its tokens live in the Keychain under `dev.ibuddy.account.openai.chatgpt`, a service name `KeychainSecretStore` gives plugins no way to reach (they get `dev.ibuddy.secrets.<pluginId>`). See [ADR 0016](decisions/0016-chatgpt-sign-in-on-ios.md).

**Web search.** A provider that can search the web itself declares `supportsWebSearch`, and the agent then sets `ChatRequest.webSearch` on every request of the turn. Only ChatGPT does: it offers OpenAI's hosted `web_search` tool next to the function tools, without forcing it, so the model decides. The provider reports a search starting and finishing (`.webSearch`) and each page the answer cites once (`.citation`, `http` and `https` only). If OpenAI refuses search for the account (`subscription_sharing_unsupported_capability` on `tools`), the provider sends the request once more without it and tells `ChatGPTAccount`, which stops offering search with that model until sign-out, another account or a relaunch. In the agent, the first search of a turn makes it untrusted before anything else is reported, searches in a row show one "Searching the web…" status, and `TurnRecorder` saves the cited pages on the turn's last answer with text (`MessageRecord.sources`). Search results never enter IBuddy's history: the answer's text carries its citations.

### 3.2 Plugins

There are three kinds, all behind one interface:
- **Native plugins** are compiled into the app and registered in `App/AppEnvironment.swift`, the composition root. App Store rule 2.5.2 forbids downloading code, so there is no other way to ship them.
- **Remote plugins** are MCP servers. The `MCPPlugin` adapter wraps each configured server.
- The **Shortcuts bridge** (later) runs the user's Shortcuts.

```swift
// SDK 0.7.0. `sourceConnectors()` and `sourcePreviewers()` are additive methods with default
// implementations. `backgroundWork()` is not part of the SDK: indexing runs in the platform's `IndexScheduler`.
protocol IBuddyPlugin: Sendable {
    static var manifest: PluginManifest { get } // id, name, version, sdkVersion, summary (one line, at most
                                                // 200 characters; it is what routes the plugin), category,
                                                // permissions, provides, requires, dataPolicy (cloudAllowed)
    init(context: any PluginContext)
    func tools() async -> [any AssistantTool]
    func contextProviders() -> [any ContextProvider]   // default: none
    func renderers() -> [any ResultRenderer]           // default: none (SwiftUI cards)
    func settings() -> PluginSettings?                 // default: nil
    func sourceConnectors() -> [any SourceConnector]   // default: none (how Settings › Sources connects a folder)
    func sourcePreviewers() -> [any SourcePreviewer]   // default: none (what opens a cited note or file)
    func service(for key: ServiceKey) -> (any PluginService)?  // default: nil
}

protocol AssistantTool: Sendable {
    var name: String { get }
    var description: String { get }
    var parameters: JSONSchema { get }
    var effect: ToolEffect { get }   // .read | .write | .externalSend | .destructive
    var trust: OutputTrust { get }   // .trusted | .untrusted
    func confirmationSummary(for arguments: JSONValue, context: ToolContext) -> String?  // default: nil
    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput
}

struct ToolOutput {
    var forModel: JSONValue
    var attachments: [Attachment]  // UI cards
    var images: [ToolImage]        // pictures for a model that reads images; prepared by the Agent
    var citations: [SourceCitation] // notes and files the result links to with ibuddy-source://
    var actions: [ToolAction]      // buttons, such as .openSettings
    var isError: Bool
    var trust: OutputTrust?        // per-result claim; can only make the result stricter
    var cloudAllowed: Bool?        // per-result policy; false restricts the result to on-device models
}

protocol PluginContext: Sendable {
    var pluginID: String { get }
    var storage: any PluginStorage { get }         // namespaced per plugin
    var secrets: any SecretStore { get }           // Keychain, namespaced per plugin
    var permissions: any PermissionsBroker { get }
    var http: any HTTPClient { get }
    var logger: Logger { get }
    var knowledge: any KnowledgeIndex { get }      // this plugin's sources only; default: unavailable
    var files: any FileAccess { get }              // folders the user granted this plugin; default: unavailable
    func service<Service: PluginService>(_ service: Service.Type) -> Service?
}
```

**Tool identity.** A tool has a permanent `ToolID` (`<pluginId>.<toolName>`), used for preferences, routing history and logs. The name the model sees is the plain tool name, and it is qualified as `<pluginId>_<tool>` only when two enabled plugins declare the same name.

**Ports live below their implementers.** The SDK declares `PluginStorage` and `PermissionsBroker`, and Core declares `SecretStore`, `HTTPClient`, `AccessTokenSource` and `ConfirmationPresenter`, so the Agent, providers and plugins depend on protocols only. Services and the App implement them. `IBuddyPluginSDK` re-exports Core, so a plugin still sees `SecretStore` and `HTTPClient` through `import IBuddyPluginSDK`. `HTTPClient.lines(for:)` streams a response line by line, and its default implementation buffers through `send`.

**Versioning.** `SemanticVersion.sdk` is `0.7.0`. A plugin loads only when it targets the same major version, and while the major version is 0 the same minor version too.

### 3.3 Capabilities with backends the user can swap

The SDK defines capability protocols: `MusicService`, `PlacesService`, `CalendarService`, `MailService` and `WebSearchService`. A plugin declares `provides: [.music]`. The capability's tools (`music_play`, `places_search`, …) are **defined in the SDK**, and the Agent registers each one **once**. At runtime the tool calls whichever backend `UserPreferences` names, so adding Spotify means adding a backend, not a new tool.

### 3.4 Plugins can provide services to other plugins

A plugin can **provide a service** that other plugins **require**. `context.service(SomeService.self)` resolves it.
- At startup, `PluginCatalog` checks the dependency graph and rejects cycles and missing providers.
- If a provider plugin is disabled, the plugins that depend on it lose only the features that need it, and Settings explains why.

### 3.5 Retrieval as a platform service

Retrieval is not a plugin ([ADR 0023](decisions/0023-retrieval-as-platform-service.md), which supersedes [0009](decisions/0009-knowledge-as-plugin.md)). A plugin that holds knowledge (an Obsidian vault, later mail or files) describes it, and the platform indexes and searches it.

- **In the SDK** (`IBuddyPluginSDK`): the value types (`SourceDocument`, `KnowledgeBlock`, `SearchRequest`, `KnowledgeHit`, `SourceStatus`), and the protocols `KnowledgeSource`, `KnowledgeIndex`, `Embedder`, `FileAccess`, `SourceConnector` and `SourcePreviewer`. `PluginContext` carries two handles bound to the plugin's own id: `context.knowledge` (register sources, search them) and `context.files` (security-scoped folders the user chose, read through `NSFileCoordinator`, never outside the grant). A plugin can't see another plugin's sources or folders.
- **In `IBuddyServices`:** `KnowledgeEngine` knows nothing about Obsidian. It chunks the typed blocks a source emits (headings are kept as a header on every passage; tables repeat their header row), and keeps one SQLite file per owner in the App Group, protected until first unlock and deleted when the source is disconnected. Search is hybrid: meaning (brute-force cosine over `Float32` vectors) and words (FTS5 `unicode61` and `trigram`), fused by reciprocal rank fusion, with no per-language code. Without the search model it matches words only and says why. `IndexScheduler` indexes when a source connects, at launch, when the app becomes active, on Reindex, and in a background processing task.
- **The search model** is EmbeddingGemma 2's text encoder converted to Core ML (273 MB), checked against a stored probe vector after every load. A Debug build bundles it from `scripts/build-search-model.sh` (`Config/SearchModel/`, never committed). A Release build downloads it as a Background Assets pack after the user agrees, asking before cellular data. Extensions never load it.
- **Policy:** `cloudAllowed` is set per source (on by default, switched in Settings › Sources). The Agent combines the policy of every source a plugin owns into each of that plugin's tool results, so `read_note` is covered as well as search ([SECURITY_MODEL.md](SECURITY_MODEL.md)).
- **Tools** belong to the plugin: Obsidian's `search_notes` and `read_note` call `context.knowledge` and `context.files`. Results carry `ibuddy-source://` links. The Agent's `CitationLedger` swaps each for an opaque id issued for the turn and sends a `TurnEvent.noteCitation`, and only ids in the ledger become chips in the answer.
- **Pictures from tools:** `ToolOutput.images` are prepared by the Agent (`ImagePreparer`: 2048 px, no metadata), counted in `ContextBudget`, and sent to a model that can read them (`input_image` for ChatGPT, a follow-up request with the images for the on-device model). A model that can't read images gets their names and text.
- **Screens:** Settings › Sources (`SourcesView`, `SourceStatusRow`) over `SourcesControlling`, which the app answers in `App/System/KnowledgeStack.swift`; the note preview sheet (`NotePreviewSheet`), which a plugin feeds through its `SourcePreviewer`; and `NoteBlockCard` for tables, code, tasks and pictures in a chat.

### 3.6 Context providers

Every request automatically gets:
- the date, time, timezone and locale;
- user memory and profile;
- the location, if the user granted it;
- project instructions;
- context added by plugins.

## 4. Projects and attachments

**Projects** are part of core, because they own conversations. Each project holds:
- a name and instructions;
- `knowledgeSources`, stored as references to the sources a plugin registers with `context.knowledge`;
- defaults: the provider or routing policy, which plugins are enabled, and `cloudAllowed`;
- its conversations.

Each project is exposed to Siri and Shortcuts as a `ProjectEntity`.

**Input attachments** (`InputAttachment`, with a kind: image or document) come from the composer today, and from the Share Extension and the `IntentFile` parameter in later M4 changes. The path from a file to a model is one pipeline, built in `rework-chat-experience`:

| Step | Where | What happens |
|---|---|---|
| Choose | IBuddyUI: `ComposerAttachmentsModel`, Photos, Camera, Files, paste, drop | At most 10 per message, 25 MB each, supported types only |
| Prepare | IBuddyServices: `AttachmentPreparer` over `ImagePreparer` and `DocumentTextExtractor` | An image is downscaled to 2048 px and rewritten with no metadata. A document's text is read on the device: text and RTF directly, PDF with PDFKit (Vision OCR for pages with no text layer), DOCX, XLSX and PPTX with the in-house `OOXMLReader` ([ADR 0018](decisions/0018-on-device-attachment-extraction.md)). No network request |
| Keep | IBuddyServices: `FileAttachmentStore` | One folder per conversation in the app group, complete file protection. The folder is the unit of deletion. A sweep at launch removes files no message references |
| Save | IBuddyAgent: `ConversationTurnRunner` | The message is saved with its attachments (`MessageRecord.inputAttachments`), so history, Retry and a stop's offer all rebuild them |
| Resolve | IBuddyAgent: `ContextBudget`, then `TurnAttachments` | The budget picks which messages fit without reading any file (images by a fixed estimate, text by its length). Only then are the kept messages' files read, once per turn, into `ChatMessage.parts`: text wrapped as untrusted data, images as bytes for a model that reads them, a note for one that doesn't |
| Route | IBuddyAgent: `ModelRoutingPolicy` | A model that can't read or take the images is never served for the turn. The turn stops and offers one that can, or in the switching mode moves to it. `ConversationRouting.snapshot` and `ModelRoutingPolicy.preview` give the composer the same answer before sending |
| Send | IBuddyProviders | `ResponsesMapping` sends `input_image`; the on-device provider passes images to the system model when it reports vision. Providers read only `parts`, never files |

Large files are cut to fit the model's window, with a notice. A connected folder (the Obsidian vault) is indexed for search by the retrieval service (§3.5).

**A conversation's model** is saved with it (`ConversationRecord.chosenProviderID` and `chosenModelID`): the choice made in the title menu, or the Settings default saved when its first message is sent. Changing the default later never moves an existing conversation. `TurnRequest.conversationProviderID` and `modelIDs` carry it to the orchestrator, and `LLMProvider.capabilities(forModel:)` reports that model's context window.

## 5. Agent loop

`IBuddyAgent.Orchestrator` is **one code path** for the app, Siri, the Action Button and Shortcuts:

1. **Assemble context:** context providers plus the project's instructions.
2. **Route tools** (`ToolRouter`, `PluginToolRouter`). The model that answers chooses the plugins it needs, never a word list and never a second model call, so it works in any language ([ADR 0020](decisions/0020-plugins-as-skills.md)):
   - **a cloud model gets every enabled plugin's tools** while they fit within its `maxTools`. When they don't, plugins used in the last three turns come first, then registration order, whole plugins only, and the log records it;
   - **the on-device model gets plugins as skills.** Each enabled plugin is a `ToolGroup`, offered as an **opener**, a tool with no arguments named `open_<plugin>` and described by the plugin's manifest `summary`, next to a **`reply`** tool for answering without any app. Every plugin starts the turn closed, except one whose tool was already called after the user's latest message (a resumed turn). The provider carries the steps out inside one response with a Dynamic Profile: (1) while nothing has been called, the model must call a tool (`.chooseFirst`, `.required`) and can pick an opener, an open plugin's tool or `reply`; (2) after an opener, that plugin's tools join; (3) after a plugin's tool, every open tool and the remaining openers are `.allowed`, so the model answers or calls again; (4) after `reply`, no tools, so the model writes its answer. The model sees the whole conversation, so "make this longer" is about the poem and "and tomorrow?" is about the calendar. Openers and `reply` are the provider's own: they never reach the agent, need no confirmation and are not saved;
   - only the tools of an open plugin can run, within `maxTools`, and a plugin whose tools don't fit gets no opener;
   - the tool names `reply` and any starting with `open_` are reserved; the catalog leaves such a tool out and logs a developer error once;
   - a turn limited with `allowedTools` (the calendar Siri intent) gets exactly those tools and no openers or `reply`, and its first request must call one (`.required(toolNames:)`);
   - the context budget counts the tools in no group, the largest `maxTools` grouped definitions and the provider's own overhead;
   - `search_knowledge` is included whenever the current scope has sources.
3. **Route the model** (`ModelRoutingPolicy`):
   - the modes are `userDefault` (the initial one: only the preferred model), `fallbackChain` (preferred, then on-device, then others), `onDeviceOnly` and `cloudOnly`; `auto` is M3;
   - **`cloudAllowed` is enforced at every level, and the strictest setting wins**;
   - **a provider that can't serve ends the turn instead of the app switching on its own.** `ModelRoutingPolicy.decide` returns `.serve([providers])` or `.stop(ProviderStop)`. The stop names the reason (`StopReason`: unavailable, network, rate limited, model not offered, data must stay on-device) and offers the next allowed provider. Only `fallbackChain` moves to the next provider by itself, once, before any output, on a network or availability failure. A rate limit stops in every mode;
   - restricted data (`cloudAllowed == false`) stops in `userDefault` with "must stay on-device", and continues on-device in `fallbackChain`, announced with `conversationStaysOnDevice`. A conversation the user chose to finish on-device stays on-device.
4. **Ingest attachments** for the chosen model.
5. **Context budget:** trim or summarize history, attachments and tool output to fit the model's window.
6. **Loop:** stream, call tools, feed results back, up to a step limit, with cancellation.
7. **Confirm** `.write`, `.externalSend` and `.destructive` tools through `ConfirmationPresenter`. In the app it's a sheet; in intents it's `requestConfirmation`.
8. **Render** result attachments with the plugin's renderer, or the generic card.

### 5.1 How M0 turned out

What the implementation settled, where it differs from the first sketch:

- **`ConversationTurnRunner` is the one entry point for every surface.** The app, Siri, the Action Button and Shortcuts all call `TurnRunner.run` / `resume`, which saves each turn in its conversation as it happens. `Orchestrator` itself writes nothing. `QuickActionRunner` wraps it for intents: new conversation in General, soft deadline, hand-off.
- **Confirmations belong to the turn.** `TurnRequest.confirmations` replaces the orchestrator's presenter for one turn, so an intent turn asks through the system's confirmation UI while the app's sheet isn't involved. `SurfaceConfirmationPresenter` is the app's default and can be switched to another surface. `ConfirmationPolicy` is a pure function of effect, always-allow and taint.
- **Tools are keyed by `ToolID`** (`<pluginId>.<toolName>`) everywhere that outlives a turn: always-allow choices, routing history, logs.
- **Ports in lower layers.** Core declares `KeychainAccess`, `LogSink`, `ConfirmationPresenter`, `RoutingMode`, `TurnTimeBudget`, `SecretStore`, `HTTPClient`, `AccessTokenSource`, the turn errors and the `LLMProvider.tokenEstimator`. The SDK declares `PluginStorage` and `PermissionsBroker`. Services and the App implement them.
- **Data policy travels with messages.** A saved message stores the turn's effective `cloudAllowed`, the source that restricted it and whether it holds untrusted content, so a later turn that includes it is restricted the same way until it is trimmed out. This is conservative: restricted history keeps a turn on-device while it is in the request.
- **The time budget stops while the user is asked.** `TurnTimeBudget.paused` wraps confirmations and system permission prompts.
- **The permission prompt wait is set per turn.** `PermissionPromptWait` is a task-local the quick-action runner sets, so one broker serves both the app (no wait) and intents (10 s).
- **The tool bridge to the on-device model (D3)** was verified on a Mac with Apple Intelligence, not yet on an iPhone. See ADR 0013.

**Stopped turns.** The turn ends with `TurnOutcome.providerStopped(ProviderStop, TurnCheckpoint)`. The checkpoint keeps the history, the completed tool calls and any streamed text, so continuing never runs a tool twice. `ConversationTurnRunner` saves the stop on the assistant message (`StoredStop`: the reason as JSON, the offered provider and whether it is retired). `TurnRunner.resume(…, provider:)` continues from the checkpoint with the chosen provider for that one turn. It bypasses routing but still enforces `cloudAllowed` and a conversation that stays on the device. See [ADR 0017](decisions/0017-stop-instead-of-switch.md). A new user message, or an answered resume, retires the stop's actions, and the card becomes a note. Quick actions return the stop's message and the conversation holds the card, so opening IBuddy shows what to do. The UI side is `ProviderStopCard` (see [DESIGN.md](DESIGN.md)).

**Schema.** SwiftData has `SchemaV1` to `SchemaV4`, each a lightweight migration from the one before. V2 adds the stored stop to a message and the "stays on-device" mark to a conversation. V3 adds a conversation's model, a message's input attachments and the model that wrote an answer. V4 adds a message's cited web pages (`sources`, an encoded `[WebCitation]`, read back dropping anything that isn't `http` or `https`).

### 5.2 Dictation in the composer

Dictation never goes through the agent. It turns speech into draft text, and the draft is sent like typed text. See [ADR 0015](decisions/0015-on-device-dictation.md).

- **`DictationService`** (Core) is the port: supported languages, install state, `prepare` (download with progress), `start` (a stream of provisional and settled text, the audio level, interruptions and the end), `finish` and `cancel`. `DictationLanguageMemory` remembers the last four languages, and `UserPreferences` implements it.
- **`SpeechAnalyzerDictationService`** (Services) implements it with `SpeechAnalyzer`: `SpeechTranscriber`, or `DictationTranscriber` for a language the first doesn't handle. An `AVAudioEngine` tap converts the microphone's audio to the analyzer's format in memory. Audio is never written to disk or sent anywhere. Route changes restart capture once, and an audio-session interruption ends the session.
- **`DictationModel`** (UI) owns the flow: permissions through a `PermissionsBroker` of its own, over `SpeechPermissionAdapter`, so the plugins' broker can never ask for the microphone, the language (recent, then the keyboard's, the preferred languages, English (United States)), downloads, and one commit step that every way of stopping goes through. That step waits up to one second for the recognizer's last correction, then writes the words into the draft at the cursor with `DictationInsertion`. With VoiceOver on it announces "Listening" and starts capture only after the announcement ends. `stop()`, called when the chat goes away, ends capture and keeps the words.
- **The composer** (`ComposerDictation` in DesignSystem) gets plain values and closures, so the design system doesn't import Speech.
- **Tests and UI tests** use `FakeDictationService` (TestSupport) and, in debug builds, `--mock-dictation`, which installs `ScriptedDictationService` and grants the permissions so no system prompt appears.

M13's voice Quick Ask reuses `DictationService`.

## 6. Security

See [SECURITY_MODEL.md](SECURITY_MODEL.md). In summary:
- untrusted output is wrapped as data;
- once untrusted content is in a turn, every side-effecting tool asks for confirmation, even if always-allowed. `.externalSend` and `.destructive` tools can never be always-allowed;
- secrets stay in the Keychain;
- nothing is logged in plain text;
- there is no telemetry.

## 7. Repository layout

```
App/  Widgets/  ShareExtension/          app targets (thin)
Packages/IBuddyKit/                      core modules + tests + DocC
Packages/IBuddyPlugins/                  one target per plugin
Config/                                  xcconfigs (Local.xcconfig is gitignored)
openspec/                                specs and changes
Evals/                                   real-model scenario evals (not CI-gated)
scripts/                                 enforcement scripts
docs/                                    this documentation and ADRs
```
