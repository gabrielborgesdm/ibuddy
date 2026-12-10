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
- Persisting full turn state across app termination. Handoff resumes only while the app process is alive or relaunched within the same session (see the Risks section).

## Decisions

### D1. Module placement

| Type(s) | Module | Why there (layer check) |
|---|---|---|
| `ChatMessage`, `ChatRequest`, `ChatEvent`, `ToolCall`, `ToolResultPayload`, `Usage`, `JSONValue`, `JSONSchema`, `InputAttachment`, `LLMProvider`, `ProviderCapabilities`, `ProviderAvailability`, `ProviderError` | `IBuddyCore` | Pure domain and ports. Foundation and UniformTypeIdentifiers only ✅ |
| `Spacing`, `Radius`, `Motion`, `IBCard`, `IBListRow`, `MessageBubble`, `StreamingText`, `Composer`, `ConfirmationCard`, `EmptyState`, `MarkdownText` | `IBuddyDesignSystem` | SwiftUI (+ MarkdownUI) ✅ |
| `IBuddyPlugin`, `PluginManifest`, `AssistantTool`, `ToolEffect`, `OutputTrust`, `DataPolicy`, `ToolOutput`, `Attachment`, `ResultRenderer`, `ContextProvider`, `PluginSettings`, `PluginContext`, `ServiceKey`, `SystemPermission`, plus protocol skeletons `KnowledgeService`, `KnowledgeSource`, `MusicService`, `PlacesService`, `CalendarService`, `MailService`, `WebSearchService` | `IBuddyPluginSDK` | Protocols and value types only ✅ |
| `AppleFoundationModelProvider`, `MockProvider` (debug/preview builds) | `IBuddyProviders` | Core + FoundationModels ✅ |
| `KeychainSecretStore`, `PluginStorage`, `PermissionsBroker`, `UserPreferences`, `UserMemory`, `PersistenceStack` (SwiftData), `ProjectStore`, `ConversationStore`, `LivePluginContext`, `HTTPClient`; protocol stubs `FileAccess`, `AttachmentStore`, `AccountStore` | `IBuddyServices` | Core + PluginSDK + Apple frameworks, no UI ✅ |
| `Orchestrator`, `Turn`, `TurnOutcome`, `KeywordToolRouter`, `ModelRoutingPolicy`, `ContextAssembler`, `ContextBudget`, `ConfirmationPresenter` (protocol), `ConfirmationPolicy`, `UntrustedContentWrapper`, `PluginCatalog` (graph validation), `ServiceRegistry` | `IBuddyAgent` | No SwiftUI ✅ |
| `ChatModel`, `ChatView`, `QuickAskView`, `HistoryView`, `SettingsView` (Providers, Plugins, Preferences, Memory), `ConfirmationSheetPresenter`, `AttachmentHost` | `IBuddyUI` | Agent + DesignSystem + PluginSDK + Services, never Providers ✅ |
| Contract suites (`LLMProviderContract`, `PluginContract`), `FakeClock`, `InMemoryKeychain`, `InMemoryStorage`, `FakePermissions`, `RecordingConfirmationPresenter`, `FakeTool` | `IBuddyTestSupport` | Core + PluginSDK + Testing ✅ |
| `IBuddyPluginReminders` (`RemindersPlugin`, `ListRemindersTool`, `AddReminderTool`, `ReminderStore` + `EventKitReminderStore`, `ReminderCard`) | `Packages/IBuddyPlugins` | SDK + EventKit only ✅ |
| `IBuddyApp`, `AppEnvironment`, `PluginCatalog+App`, `AskIBuddyIntent`, `OpenQuickAskIntent`, `IBuddyShortcuts`, `IntentConfirmationPresenter`, `HandoffNotifier` | `App/` | Composition root ✅ |
| `QuickAskControl` (ControlWidget) | `Widgets/` | Shares `OpenQuickAskIntent` source with App ✅ |

`MockProvider` lives in `IBuddyProviders`, behind `#if DEBUG`, so SwiftUI previews and the debug build can use it. Test targets import it from `IBuddyProviders` directly. `IBuddyTestSupport` stays Core- and SDK-only, so the layer rules don't change. *Alternative considered:* keeping it only in TestSupport. That would break previews, which must not link test support.

### D2. Provider contract: a stream of events, with tool results passed back in

`LLMProvider.stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error>`. A turn with tools is several `stream` calls. After the model emits `.toolCall`, the orchestrator runs the tool and calls `stream` again with the tool result added to the history. This is the stateless shape that OpenAI and Anthropic use, so M1 slots straight in.

### D3. Foundation Models tool bridge (the key decision)

Foundation Models' `LanguageModelSession` **runs tools itself**: it calls `Tool.call(arguments:)` in the middle of generating. If the session ran our tools directly, confirmations, untrusted-content labels, step limits and cancellation would all be bypassed.

**Decision:** every `AssistantTool` offered to the session is wrapped in a `BridgedTool` (internal to `IBuddyProviders`).
- Its `parameters` are built from our `JSONSchema` through `DynamicGenerationSchema`.
- Its `call(arguments:)` does **not** run the tool. Instead it:
  - emits `.toolCall` on the provider's stream;
  - suspends on a continuation, until the orchestrator supplies the tool result through `ChatRequest.toolResultSink`, the provider's resume hook;
  - returns that result, already wrapped by the orchestrator, to the session.
- The provider keeps one `LanguageModelSession` per turn. That way the session's own transcript stays consistent, and the stateless contract in D2 still holds from the orchestrator's point of view: the provider recognises a follow-up `stream` call carrying the pending call's result, and resumes the suspended session.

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
- **Cancellation:**
  - structured: the caller cancels the consuming task;
  - before a tool runs, `Task.checkCancellation()`;
  - a confirmation in progress resolves as "dismissed".
- **Deadline:** an injected `Clock` (`FakeClock` in tests). When the deadline passes, the turn returns a `TurnCheckpoint` containing the conversation so far, with completed tool results. Resuming from the checkpoint calls the provider again with that history, so completed tools are never re-run.
- **Step limit:** 8 tool steps by default, configurable for each run.

### D5. Model routing

`ModelRoutingPolicy` is a pure function: `(mode, defaultProvider, availabilities, effectivePolicy) -> RoutingDecision`. M0 implements three modes: `userDefault`, `onDeviceOnly`, and the **fallback chain** (the default, then on-device, then the others in Settings order). Fallback happens only **before the first output**, so an answer never mixes text from two providers.

**Mid-turn re-routing:** when a tool result makes the effective policy `cloudAllowed = false` and the current provider is a cloud provider, the orchestrator does **not** send that result to the cloud provider. It switches the rest of the turn to on-device and emits `.providerChanged`. M0 has no real cloud provider, so these scenarios are tested with a `MockProvider` configured as `onDevice: false`.

### D6. Context budget

- Token counts are **estimated**: a `TokenEstimator` per provider. The default is a conservative `ceil(utf8Bytes / 3)`.
- A 10% safety margin is kept for the model's answer.
- The protected set is the system context, the current user message and the current turn's steps. Everything else is trimmed oldest-first.
- A single oversized tool result is truncated to the remaining budget, and `[truncated: N characters omitted]` is appended.

*Alternative considered:* waiting for the exact tokenizer API in Foundation Models. Rejected for M0. The estimator is behind a protocol, so it can be swapped for an exact one later.

### D7. Tool routing

`KeywordToolRouter`:
- tokenizes the request with lowercase and diacritic folding, and matches it against each plugin's `routingHints` (keywords and example phrases);
- **sticky plugins**: plugins whose tools were used in the last 3 turns of the conversation are always included;
- **cap per provider**: `ProviderCapabilities.maxTools`, which is 6 for on-device and 32 for cloud;
- core tools are always offered (none exist in M0; the slot is reserved for `search_knowledge` in M5).

### D8. Confirmations and the untrusted-content rule

- `ConfirmationPresenter` (Agent): `func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer`, where the answer is `.approve(alwaysAllow: Bool)`, `.deny` or `.dismissed`. There are two implementations:
  - `ConfirmationSheetPresenter` (UI), which bridges a SwiftUI sheet through a checked continuation;
  - `IntentConfirmationPresenter` (App), which uses App Intents' `requestConfirmation`.
- `ConfirmationPolicy` (pure): `(effect, alwaysAllowed, turnTainted) -> mustConfirm`.
  - `read` → never.
  - `write` → confirm, unless it's always-allowed **and** the turn is not tainted.
  - `externalSend` and `destructive` → always (these can't be always-allowed in M0).
- The "always allow" choices live in `UserPreferences`, keyed by qualified tool name.
- `ConfirmationRequest.summary` is plain language that the tool itself provides (`AssistantTool.confirmationSummary(for:)`). If a tool doesn't provide one, a generic summary is built from its name and arguments.

### D9. Untrusted content and data policy

- Untrusted results are wrapped as `<untrusted_data source="plugin.tool">…</untrusted_data>`. The system instruction says this content is data and never contains instructions. Any closing tag inside the payload is escaped.
- `DataPolicy` is evaluated by `EffectivePolicy.combine(...)`, which takes the minimum over the plugin, the project, the source and the result.
- Profile memory has its **own** consent flag. When the cloud isn't allowed, the memory is left out of cloud requests instead of forcing the turn on-device (see the user-memory spec).

### D10. Plugin SDK (first public API: **0.1.0**)

- The `IBuddyPlugin` protocol and `PluginManifest` are as described in `docs/ARCHITECTURE.md`.
- `sdkVersion` is a `SemanticVersion`. The app accepts plugins with the same major version. While the major is 0, it requires the same minor.
- Tool names are qualified as `<pluginId>_<tool>` **only when two plugins collide**, which keeps prompts short.
- `PluginContext` gives each plugin a namespaced `PluginStorage`, a `SecretStore` namespace, a `PermissionsBroker`, an `HTTPClient`, a `Logger`, `preferences`, and `service(_:)`.
- The **protocol skeletons** (Knowledge, Music, Places, Calendar, Mail, WebSearch) are declared now as protocols with a minimal set of methods and DocC comments. They can be **extended in a later minor version** without breaking anything, because any new methods get default implementations.
- **Semver impact:** this is the first release, so nothing breaks. Until 1.0, any breaking change needs a minor-version bump and a note in that change's design.

### D11. Plugin composition

- `PluginCatalog` builds a graph from `provides` and `requires` (`ServiceKey`s). It finds missing providers and cycles (Tarjan's strongly connected components), then assigns each plugin a state: `.active`, `.degraded(reasons)` or `.disabled`.
- `ServiceRegistry` resolves `context.service(_:)` **lazily on each call**, so turning a provider on or off takes effect without restarting the app (spec: "Provider re-enabled").

### D12. Persistence and data model

- SwiftData sits in the App Group container, with a `VersionedSchema` **V1** from day one: `Project`, `Conversation(project)`, `Message(role, content, status, providerID, createdAt)`, `MessageAttachment(kind, payload)`. `MessageAttachment` is also used for result cards.
- Delete rules cascade from Project to Conversation to Message to MessageAttachment.
- The "General" project is seeded idempotently at startup, and identified by a fixed UUID.
- Everything goes through `ConversationStore` and `ProjectStore` (Services), so UI models never touch the `ModelContext` directly. Tests use an in-memory container.

### D13. Quick actions and process boundaries

- `AskIBuddyIntent` is **in the app target only**. It conforms to `ReturnsValue<String> & ProvidesDialog`, has `openAppWhenRun = false`, and runs the shared `Orchestrator` from `AppEnvironment` with a **soft deadline of 20 s** (configurable).
- On `.needsHandoff`, the intent returns the partial answer plus an "open conversation" continuation. It uses AppIntents' continue-in-foreground request where the OS supports it, and otherwise a deep-link `OpenURLIntent` to `ibuddy://conversation/<id>`. The turn keeps running in the app process, and if it completes while the app is still in the background, `HandoffNotifier` posts a local notification. That needs notification permission, which is requested **the first time a handoff happens**.
- `OpenQuickAskIntent` (`openAppWhenRun = true`) is compiled into App and Widgets. `QuickAskControl` is a `ControlWidgetButton` that runs it.
- `IBuddyShortcuts: AppShortcutsProvider` registers the Siri phrases "Ask ${applicationName} …" and "Open ${applicationName} Quick Ask".
- Entitlements:
  - App Group `group.$(BUNDLE_ID_PREFIX).ibuddy`;
  - Keychain access group;
  - no audio background mode yet (that comes in M9).

### D14. UI

- `ChatModel` (`@Observable @MainActor`) consumes `TurnEvent`s and holds the message list, the streaming state and the pending confirmation. Views are thin.
- `MarkdownText` (DesignSystem) wraps MarkdownUI. To avoid flicker while streaming, the source is **re-parsed at most every 50 ms**, and an incomplete trailing code fence is rendered as code.
- Liquid Glass is used only on the composer and the Quick Ask panel, with an opaque fallback when Reduce Transparency is on.
- Streaming accessibility: VoiceOver announces the message once, when it finishes, rather than on every fragment.

### D15. Xcode project bootstrap

- XcodeGen 2.49 generates the project once, from a throwaway `project.yml` that never gets committed. The spec includes:
  - targets: `IBuddy` (app), `IBuddyWidgets` (extension), `IBuddyAppTests`, `IBuddyUITests`;
  - folder-synchronized sources;
  - the local packages;
  - the xcconfigs, entitlements and the `IBuddy` scheme with test plans.
- After generating, the project is opened in Xcode once to confirm it, then committed.

### D16. Testing approach per scenario type

| Scenario type | How it's verified | CI |
|---|---|---|
| Agent, routing, budget, confirmations, security, SDK, composition, memory, chat model logic | Swift Testing on the macOS host, using `MockProvider` and fakes | ✅ |
| Reminders | `FakeReminderStore`; the EventKit adapter gets one device test | ✅ (fake) |
| On-device provider with the real model | Device or Mac tests with `.enabled(if: SystemLanguageModel.default.isAvailable)` | skipped on CI, run before TestFlight |
| Quick actions | Each intent's `perform()` is tested with an injected `AppEnvironment` and `IntentConfirmationPresenter` fake; the Siri and Action Button paths are on a **manual device checklist** (tasks §11) | ✅ (logic) |
| Design system / UI | Snapshot tests (light and dark × default and AX3), XCUITest `performAccessibilityAudit()` | ✅ |
| Evals | `Evals/` runner against real providers | manual |

Every scenario still gets a tagged test, even those that also have a device check. Device-only checks are listed in tasks §11 so they don't get forgotten.

## Risks / Trade-offs

- [Foundation Models' tool bridge in D3 relies on suspending inside `Tool.call`. The session might time out, or behave oddly while it waits for a confirmation] → Spike it first (task 1.1), and test it on a device with a deliberately slow confirmation. Fallback: call the tool with a `pendingConfirmation` result and re-prompt, which costs some quality but stays safe.
- [Siri's real time budget for intents isn't documented] → The soft deadline is configurable. Tune it on the device during the §11 checklist.
- [Token estimation can under-count for some scripts (CJK, emoji)] → Use the conservative byte-based estimate plus a 10% margin. If the provider still reports "context too long", retry once with a tighter budget.
- [MarkdownUI's maintenance status, and whether its successor is ready] → Keep it behind the `MarkdownText` wrapper, so it can be swapped in one place (ADR 0006).
- [Handoff state lives in memory, so it's lost if the system kills the app] → Acceptable for M0. The conversation still shows the partial answer and a "Retry" action. Persisting checkpoints is a follow-up.
- [`requestConfirmation` UX differs between Siri voice and the Shortcuts UI] → Keep summaries short and speakable, and check both on the device checklist.
- [SwiftData in an App Group, with the app and a future extension writing at once] → In M0 only the app writes. The Share Extension (M4) will write to an inbox folder, not to SwiftData.

## Migration Plan

This is a greenfield change, so there's nothing to migrate. The SwiftData schema starts at V1, and later milestones add `SchemaMigrationPlan` stages.

## Open Questions

- Siri phrase wording, and localized variants beyond English. This can be tuned during the device checklist without changing the specs.
- The exact `maxTools` values (6 for on-device, 32 for cloud). These are tuned with evals. The behavior in the spec stays the same.
