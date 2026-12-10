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
| `IBuddyPluginSDK` | Plugin, tool, capability and service protocols (incl. `KnowledgeService`). Semver, re-exports Core and DesignSystem | Core, DesignSystem |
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

- **App Group** container: the SwiftData store, attachment copies, and plugin storage (including the Knowledge indexes). **Keychain access group**: secrets. The app, Widgets and ShareExtension can all reach both.
- **`AskIBuddyIntent` lives only in the app target**, so it runs in the app's process (launched in the background). Extensions never run the model, because of their memory limits. `OpenQuickAskIntent` is shared with the Widgets target for the Control Center / Action Button control.
- **Intent time budget.** If a run passes its soft deadline, the intent returns a partial answer plus "continue in IBuddy". The run resumes when the app opens, or the result arrives as a local notification.
- **Audio from intents** goes through `AudioPlaybackIntent`, and the app has the audio background mode.
- **Location from Siri** uses "when in use" authorization together with `CLServiceSession`.
- **Share Extension** only copies items into the App Group inbox, then hands off to the app.
- **Data model, fixed from day one:** `Project` (with a seeded "General" project), `Conversation(projectID)`, `Message`, `MessageAttachment`.

## 3. Extension points

### 3.1 Model providers

```swift
protocol LLMProvider: Sendable {
    var id: ProviderID { get }
    var capabilities: ProviderCapabilities { get } // streaming, tools, vision, onDevice, contextWindow,
                                                   // knowledgeCutoff, nativeWebSearch
    func availability() async -> ProviderAvailability
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error>
}
// ChatEvent: .textDelta(String) | .toolCall(ToolCall) | .finished(Usage?)
```

Each provider translates the shared tool format into its own:
- Foundation Models: `DynamicGenerationSchema`;
- OpenAI: function calling;
- Anthropic: `tool_use`.

The future self-hostable proxy is just another provider.

### 3.2 Plugins

There are three kinds, all behind one interface:
- **Native plugins** are compiled into the app and registered in `App/PluginCatalog.swift`. App Store rule 2.5.2 forbids downloading code, so there is no other way to ship them.
- **Remote plugins** are MCP servers. The `MCPPlugin` adapter wraps each configured server.
- The **Shortcuts bridge** (later) runs the user's Shortcuts.

```swift
protocol IBuddyPlugin: Sendable {
    static var manifest: PluginManifest { get } // id, name, version, sdkVersion, summary, category,
                                                // routingHints, permissions, provides, requires,
                                                // dataPolicy (cloudAllowed)
    init(context: PluginContext)
    func tools() async -> [any AssistantTool]
    func contextProviders() -> [any ContextProvider]   // optional
    func renderers() -> [any ResultRenderer]           // optional, SwiftUI cards
    func settings() -> PluginSettings?                 // optional
    func backgroundWork() -> [BackgroundJob]           // optional
}

protocol AssistantTool: Sendable {
    var name: String { get }
    var description: String { get }
    var parameters: JSONSchema { get }
    var effect: ToolEffect { get }   // .read | .write | .externalSend | .destructive
    var trust: OutputTrust { get }   // .trusted | .untrusted
    func run(_ args: JSONValue, _ context: ToolContext) async throws -> ToolOutput
}

struct ToolOutput {
    var forModel: JSONValue
    var attachments: [Attachment]  // UI cards, citations
    var trust: OutputTrust?        // per-result override (e.g. search_knowledge inherits from its sources)
    var cloudAllowed: Bool?
}
```

### 3.3 Capabilities with backends the user can swap

The SDK defines capability protocols: `MusicService`, `PlacesService`, `CalendarService`, `MailService` and `WebSearchService`. A plugin declares `provides: [.music]`. The capability's tools (`music_play`, `places_search`, …) are **defined in the SDK**, and the Agent registers each one **once**. At runtime the tool calls whichever backend `UserPreferences` names, so adding Spotify means adding a backend, not a new tool.

### 3.4 Plugins can provide services to other plugins

A plugin can **provide a service** that other plugins **require**. `context.service(KnowledgeService.self)` resolves it.
- At startup, `PluginCatalog` checks the dependency graph and rejects cycles and missing providers.
- If a provider plugin is disabled, the plugins that depend on it lose only the features that need it, and Settings explains why.

### 3.5 Knowledge (general RAG) as a plugin

`IBuddyPluginKnowledge` provides `KnowledgeService`.

- **Sources** conform to `KnowledgeSource` (defined in the SDK):
  - `documents()`, `changes(since:)` and `load(_:)`;
  - a chunking hint;
  - `dataPolicy`, `trust` and `scope`.
- **Built-in sources** are `FilesSource` (uploaded files, with OCR for images) and `FolderSource` (any folder, opened through a security-scoped bookmark). Plugins register more: the Obsidian vault, mail, and so on.
- **Scopes** are `global`, `project(id)` and `conversation(id)`. Search looks in the current conversation first, then the current project, then global.
- **Engine:**
  - markdown-aware chunking;
  - on-device `NLContextualEmbedding` by default, with cloud embeddings only when every source involved allows the cloud;
  - SQLite with `sqlite-vec`, plus FTS5 for hybrid search;
  - incremental indexing, which runs when the app comes to the foreground, on demand, and as a `BGProcessingTask`.
- **Tools:** `search_knowledge(query, sources?)`. Plugins can also expose scoped variants (Obsidian's `search_notes`). Results come back as **citations**, which the plugin that owns the source renders.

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
- `knowledgeSources`, stored as references that are resolved through `KnowledgeService`;
- defaults: the provider or routing policy, which plugins are enabled, and `cloudAllowed`;
- its conversations.

Each project is exposed to Siri and Shortcuts as a `ProjectEntity`.

**Input attachments** (`InputAttachment`: `.image`, `.file(UTType, URL)` or `.folder(bookmark)`) come from:
- the composer;
- the Share Extension;
- the `IntentFile` parameter.

`AttachmentIngestor` decides what to do with each one:

| Input | When the model can handle it | Fallback |
|---|---|---|
| Image | Sent natively to a `vision` model | Vision framework OCR plus image labels |
| Small text, code or PDF | Extracted text goes inline | n/a |
| Large file or many files | Indexed as a conversation-scoped Knowledge source | Truncated inline, with a warning |
| Folder | Registered as a `FolderSource` | Plain text search |

## 5. Agent loop

`IBuddyAgent.Orchestrator` is **one code path** for the app, Siri, the Action Button and Shortcuts:

1. **Assemble context:** context providers plus the project's instructions.
2. **Route tools:** choose plugins by their `routingHints`, and include only their tools plus a few core tools. `search_knowledge` is included whenever the current scope has sources.
3. **Route the model** (`ModelRoutingPolicy`):
   - the modes are user default, `auto`, `onDeviceOnly` and `cloudOnly`;
   - `auto` looks at knowledge freshness, how many tools are needed, the context length and whether vision is needed;
   - **`cloudAllowed` is enforced at every level, and the strictest setting wins**;
   - if the network or the cloud fails, it falls back to on-device, and the other way round.
4. **Ingest attachments** for the chosen model.
5. **Context budget:** trim or summarize history, attachments and tool output to fit the model's window.
6. **Loop:** stream, call tools, feed results back, up to a step limit, with cancellation.
7. **Confirm** `.write`, `.externalSend` and `.destructive` tools through `ConfirmationPresenter`. In the app it's a sheet; in intents it's `requestConfirmation`.
8. **Render** result attachments with the plugin's renderer, or the generic card.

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
