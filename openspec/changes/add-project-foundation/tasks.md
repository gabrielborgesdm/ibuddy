# Tasks: add-project-foundation

Conventions:
- "Red" tasks write tests tagged `@Test(.spec("<capability>/<slug>"))` and **confirm they fail for the expected reason** before any implementation. "Green" tasks make them pass.
- Run tests with `scripts/swift-test.sh [package]`.
- The design decisions D1 to D17 are in `design.md`.

## 1. De-risking spikes and project setup

- [ ] 1.1 Spike the Foundation Models tool bridge (D3) in a throwaway target: a `Tool` whose `call` suspends on a continuation for 30 s before returning. Verify on the iPhone that:
  - the session resumes correctly;
  - cancelling the task ends the session;
  - a prompt that needs two tools makes the session call them one at a time, or reveals what it does instead;
  - generation started in the foreground keeps working, or is throttled, after the app moves to the background (D13).

  Record the results (and any timeout found) in `design.md` under D3 and D13.
- [x] 1.2 Spike two things from an App Intent invoked by Siri, with the app not running:
  - location with `CLServiceSession` (to de-risk M10): an intent that returns the current city with "when in use" permission;
  - an EventKit `requestFullAccessToReminders()` call while the permission is "not determined": does the system prompt appear in Siri, and what does the call return if it doesn't (D13)?

  Record the results in `docs/decisions/0012-process-boundaries.md`. Delete the spike code afterwards.
- [x] 1.3 Generate `IBuddy.xcodeproj` once with XcodeGen (D15): the `IBuddy` app, `IBuddyWidgets`, `IBuddyAppTests` and `IBuddyUITests` targets, synchronized folders, both local packages, the xcconfigs, entitlements (App Group, Keychain group), `Info.plist` with `NSRemindersFullAccessUsageDescription`, and `PrivacyInfo.xcprivacy`. Delete `project.yml`. Verify that `xcodebuild build -scheme IBuddy -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` succeeds and the CI `app` job is green.
- [x] 1.4 Create `Packages/IBuddyPlugins/Package.swift` with an empty `IBuddyPluginReminders` target and its test target. Verify that `scripts/swift-test.sh Packages/IBuddyPlugins` runs and `swift scripts/check-architecture.swift` passes.
- [x] 1.5 Add the dependencies MarkdownUI (DesignSystem) and swift-snapshot-testing (test targets only), pinned to exact versions, citing ADR 0006 in the commit. Verify that `swift build` succeeds and `Package.resolved` is committed.
- [x] 1.6 Add String Catalogs (D16), English only, to every module with user-facing text (Core, DesignSystem, UI, `IBuddyPluginReminders`, App), declared as package resources where needed. Verify that a sample string resolves in a test, and that `swift build` and the app build succeed.

## 2. Core domain (IBuddyCore)

- [x] 2.1 Red: unit tests for `JSONValue` (round trip through `Codable`), `JSONSchema` (object, string, number, boolean, enum and array fields; required fields), and `JSONSchema.validate(_:)` (type mismatch, missing required field, unexpected enum value). Verify they fail.
- [x] 2.2 Green: implement `JSONValue`, `JSONSchema` and validation. Verify the 2.1 tests pass and coverage of the new files is at least 90%.
- [x] 2.3 Implement the message and provider types with DocC comments:
  - `ChatMessage`, `ChatRequest` with `turnID`, `ChatEvent`, `ToolCall`, `Usage`, `InputAttachment`;
  - `LLMProvider` with `finishTurn(_:)` and its no-op default, `ProviderCapabilities` including `maxTools`, `ProviderAvailability`, `ProviderError` with `userMessageKey`, whose messages resolve through Core's String Catalog;
  - `TokenEstimator`, `ToolID`;
  - the confirmation port: `ConfirmationPresenter`, `ConfirmationRequest`, `ConfirmationAnswer` (D1, D8).

  Verify that `swift build` succeeds and the DocC build has no warnings.

## 3. Plugin SDK and test support (IBuddyPluginSDK, IBuddyTestSupport)

- [x] 3.1 Implement the SDK types from D10, and set the SDK version to 0.1.0:
  - plugin and manifest: `IBuddyPlugin` (no `backgroundWork()` in 0.1.0), `PluginManifest` (including `category`), `SemanticVersion`;
  - tools and results: `AssistantTool` (including `confirmationSummary(for:)`), `ToolContext`, `ToolEffect`, `OutputTrust`, `DataPolicy`, `ToolOutput`, `ToolAction`, `Attachment`;
  - extension points: `ResultRenderer`, `ContextProvider`, `PluginSettings`;
  - context and permissions: `PluginContext`, `ServiceKey`, `SystemPermission`;
  - the service protocols `PluginStorage`, `SecretStore`, `PermissionsBroker`, `HTTPClient`;
  - the protocol skeletons `KnowledgeService`, `KnowledgeSource`, `MusicService`, `PlacesService`, `CalendarService`, `MailService`, `WebSearchService`.

  Update `docs/ARCHITECTURE.md` §3.2 to the 0.1.0 shape. Verify that `swift build` succeeds, DocC has no warnings, and `check-architecture` passes.
- [x] 3.2 Red: `plugin-sdk/result-cannot-loosen-trust` (the trust and policy combination rule on `ToolOutput`). Verify it fails.
- [x] 3.3 Green: implement the trust and data-policy combination (`EffectivePolicy.combine`, which records the strictest source). Verify 3.2 passes.
- [x] 3.4 Build the test support: `FakeClock`, `InMemoryKeychain`, `InMemoryStorage`, `FakePermissions` (grant, deny, or never answer), `RecordingConfirmationPresenter`, `FakeTool`, and the contract suites `LLMProviderContract.verify(_:)` and `PluginContract.verify(_:)`. Each contract has self-tests that run it against a deliberately broken fake and expect it to fail. Verify those self-tests pass and `check-architecture` passes (TestSupport still imports only Core and PluginSDK).

## 4. Services (IBuddyServices)

- [x] 4.1 Red: `security/secret-never-logged`, `security/plugins-can-t-read-each-other-s-secrets`, `security/auth-headers-are-redacted-in-logs` and `plugin-sdk/storage-isolation`, using a log-capturing `Logger` sink, against the Keychain store, plugin storage and HTTP client. Verify they fail.
- [x] 4.2 Green: implement `KeychainSecretStore` (namespaced, with an access group), `AppGroupPluginStorage` (namespaced) and `URLSessionHTTPClient` (injected `URLSession`, redacts auth and API-key headers). Verify the 4.1 tests pass. Verify `KeychainSecretStore` with a device or Simulator test, and the namespace logic with `InMemoryKeychain`.
- [x] 4.3 Red: `chat/general-project-exists-on-first-launch`, `chat/conversation-survives-relaunch`, `chat/deleting-a-conversation-removes-its-messages` and `chat/rename-a-conversation`, against `PersistenceStack`, `ProjectStore` and `ConversationStore`, using an on-disk temporary store for relaunch. Verify they fail.
- [x] 4.4 Green: implement the SwiftData `VersionedSchema` V1 (D12, including `role`, `status`, `toolCallID`, `toolID`, `cloudAllowed`, `restrictedBy`, `containsUntrusted` and the conversation `title`), the idempotent seeding of "General", the stores and the cascade deletes. Verify the 4.3 tests pass.
- [x] 4.5 Red: `user-memory/set-home-city` and `user-memory/clear-a-fact` against `UserMemory`, plus untagged unit tests for `UserPreferences`. The `UserPreferences` tests round-trip the always-allow set keyed by `ToolID`, plugin enablement, the routing mode and the memory cloud consent. Verify they fail.
- [x] 4.6 Green: implement `UserPreferences` (App Group defaults) and `UserMemory`. Verify the 4.5 tests pass.
- [x] 4.7 Red: `plugin-sdk/permission-requested-on-first-use` and `plugin-sdk/permission-denied` (an error result with `ToolAction.openSettings`), against `SystemPermissionsBroker` with an injected system adapter. Verify they fail.
- [x] 4.8 Green: implement `SystemPermissionsBroker` (the Reminders permission for now, with a configurable wait that returns `.needsForeground` when the prompt isn't answered, per D13), `LivePluginContext`, and stubs for `FileAccess`, `AttachmentStore` and `AccountStore`. Verify the 4.7 tests pass and `check-coverage.sh` is at least 80%.

## 5. Providers (IBuddyProviders)

- [x] 5.1 Red: run `LLMProviderContract` against `MockProvider`, covering `providers/text-response-streams-in-fragments`, `providers/tool-call-is-emitted-as-a-structured-request`, `providers/tool-results-continue-the-conversation`, `providers/context-window-is-reported`, `providers/context-exceeds-the-model-window` and `providers/request-is-cancelled-mid-stream`. Verify they fail.
- [x] 5.2 Green: implement `MockProvider` (scripted events including several tool calls in one response, configurable capabilities and availability, `#if DEBUG`). Verify the 5.1 tests pass.
- [x] 5.3 Red: `providers/on-device-model-is-turned-off`, `providers/device-is-not-eligible` and `providers/model-is-still-downloading` (availability mapping through an injected availability source). Also write bridge unit tests for D3 using a fake session:
  - a follow-up `stream` with the same `turnID` resumes the suspended call;
  - two calls made at once are emitted one at a time;
  - with no suspended session, a new session starts from the history;
  - `finishTurn(_:)` and cancellation resume the continuation with a cancellation and drop the session.

  Verify they fail.
- [x] 5.4 Green: implement `AppleFoundationModelProvider`: availability mapping, streaming, the `JSONSchema` → `DynamicGenerationSchema` conversion, `BridgedTool` with serialized calls, and the per-turn session table keyed by `turnID`. Verify the 5.3 tests pass.
- [x] 5.5 Red, then green: `providers/on-device-provider-answers-without-network`, `providers/on-device-provider-calls-an-offered-tool` and `providers/tools-are-not-sent-to-a-provider-without-tool-support`. The first two are device or Mac tests with `.enabled(if: model available)`. Verify they pass on the iPhone or on a Mac with Apple Intelligence, and are skipped (not failing) on CI.
- [x] 5.6 Red: `providers/on-device-provider-keeps-who-said-what` and `providers/tool-results-never-become-instructions`, using a fake session that records the conversation it is given. Verify they fail. Green: replace the text rendering in `AppleFoundationModelProvider` with an `OnDeviceTranscript`, and build the system model's `Transcript` from it in `SystemLanguageModelFactory`. Add a unit test for the translation and a live test that is skipped without the model. Verify they pass.
- [x] 5.7 Add the eval scenario `remembers-who-said-what` (the iPhone conversation where the model blamed the user for its own thanks), with `history:` support in the eval runner. Run it with `--provider apple` before and after 5.6 and keep both reports.
- [x] 5.8 Red: `providers/simulator-uses-the-model-of-its-host-mac`, a Simulator-only test that `SystemLanguageModelAvailability` reports what `SystemLanguageModel.default.availability` gives. It replaces `providers/simulator-has-no-model-of-its-own`. Verify it fails in the Simulator. Green: remove the Simulator override from `SystemLanguageModelAvailability`, and let the live tests run in the Simulator. Verify the scenario passes in the Simulator, and that the live tests pass there when the Simulator's iOS version matches the Mac's.

## 6. Agent (IBuddyAgent)

- [x] 6.1 Red: `plugin-sdk/duplicate-plugin-id-is-rejected`, `plugin-sdk/tool-name-collision`, `plugin-sdk/disabling-a-plugin`, `plugin-sdk/re-enabling-keeps-plugin-data`, `plugin-composition/required-service-is-resolved`, `plugin-composition/missing-provider`, `plugin-composition/dependency-cycle` and `plugin-composition/provider-re-enabled`. Also write untagged unit tests for catalog states: a valid plugin is `.active`, a 0.2.0 plugin is incompatible, and a dependent of a disabled provider is `.degraded`. The Settings-facing scenarios are tagged in 9.4. Verify they fail.
- [x] 6.2 Green: implement `PluginCatalog` (manifest validation, the SDK compatibility rule, `ToolID`s and collision-only qualification of model-facing names, the graph, Tarjan's cycle detection, states) and `ServiceRegistry` (lazy resolution) (D10, D11). Verify the 6.1 tests pass.
- [x] 6.3 Red: `agent/single-tool-call-then-answer`, `agent/multiple-steps-in-one-turn`, `agent/several-tool-calls-in-one-response`, `agent/unknown-tool-requested`, `agent/tool-fails`, `agent/invalid-tool-arguments` and `agent/step-limit-reached`. Verify they fail.
- [x] 6.4 Green: implement the `Orchestrator` loop, the `Turn` value, ordered execution of several calls from one response, argument validation, error tool results, the step limit counting every requested call, and `finishTurn` at the end of every turn (D4). Verify the 6.3 tests pass.
- [x] 6.5 Red: `agent/cancel-while-streaming-text`, `agent/cancel-before-a-pending-tool-runs`, `agent/deadline-passes-mid-turn` and `agent/resumed-turn-does-not-repeat-completed-tools` (using `FakeClock`). Verify they fail.
- [x] 6.6 Green: implement cancellation, the deadline as a time budget that pauses during confirmations and permission prompts, and resume from saved history. Verify the 6.5 tests pass.
- [x] 6.7 Red: `agent/turn-is-saved-to-its-conversation`, `agent/failed-turn-keeps-the-user-message`, `agent/second-turn-in-a-busy-conversation` and `chat/automatic-title`, against `ConversationTurnRunner` with an in-memory `ConversationStore`. Verify they fail.
- [x] 6.8 Green: implement the `TurnRunner` protocol and `ConversationTurnRunner`, covering message statuses, `.tool` messages, per-message policy, restricting source and taint labels, one running turn per conversation, and automatic titles (D4). Verify the 6.7 tests pass.
- [x] 6.9 Red: `agent/relative-dates-resolve-against-today`, `user-memory/name-used-in-context`, `user-memory/unset-facts-are-omitted` and `user-memory/profile-excluded-from-cloud`. Verify they fail.
- [x] 6.10 Green: implement `ContextAssembler` (date, time, time zone, locale, profile with cloud consent, plugin context providers). Verify the 6.9 tests pass.
- [x] 6.11 Red: `context-budget/long-history-is-trimmed-oldest-first`, `context-budget/current-turn-is-never-trimmed`, `context-budget/tool-definitions-count-toward-the-budget`, `context-budget/re-routed-turn-fits-the-smaller-window`, `context-budget/huge-tool-result`, `context-budget/message-alone-too-long` and `context-budget/provider-still-reports-context-too-long`. Verify they fail.
- [x] 6.12 Green: implement `TokenEstimator` and `ContextBudget` (D6): tool definitions counted, refit before every `stream` call, and one retry with a 30% margin. Verify the 6.11 tests pass.
- [x] 6.13 Red: `tool-routing/matching-plugin-is-offered`, `tool-routing/unrelated-plugins-are-not-offered`, `tool-routing/disabled-plugin-is-never-offered`, `tool-routing/follow-up-without-keywords` and `tool-routing/too-many-matching-plugins`. Verify they fail.
- [x] 6.14 Green: implement `KeywordToolRouter` (D7). Verify the 6.13 tests pass.
- [x] 6.15 Red: `model-routing/default-provider-is-used`, `model-routing/no-default-chosen`, `model-routing/cloud-fails-on-device-answers`, `model-routing/no-provider-can-serve`, `model-routing/on-device-only-with-model-unavailable`, `model-routing/restricted-tool-result-arrives-mid-turn` and `model-routing/restricted-data-with-no-on-device-model` (a `MockProvider` configured as cloud). Verify they fail.
- [x] 6.16 Green: implement `ModelRoutingPolicy`, the fallback-before-first-output rule and mid-turn re-routing (D5). Verify the 6.15 tests pass.
- [x] 6.17 Red: `confirmations/user-approves-a-write`, `confirmations/user-denies-a-write`, `confirmations/read-tools-run-without-confirmation`, `confirmations/confirmation-dismissed-without-an-answer`, `confirmations/always-allowed-write-runs-without-asking`, `confirmations/revoking-always-allow`, `confirmations/always-allow-survives-a-tool-rename` and `confirmations/destructive-tools-cannot-be-always-allowed`. Verify they fail.
- [x] 6.18 Green: implement `ConfirmationPolicy`, `SurfaceConfirmationPresenter` and the orchestrator integration, with always-allow keyed by `ToolID` (D8). Verify the 6.17 tests pass.
- [x] 6.19 Red: `security/untrusted-result-is-labelled`, `security/untrusted-content-forces-confirmation`, `security/trusted-only-turn-respects-always-allow`, `security/untrusted-history-taints-the-next-turn`, `security/cloudallowed-false-plugin-context-excluded-from-cloud-requests`, `security/strictest-data-policy-wins` and `security/restricted-history-is-not-sent-to-the-cloud`. Include a test proving that a payload containing `</untrusted_data>` can't escape the wrapper. Verify they fail.
- [x] 6.20 Green: implement `UntrustedContentWrapper`, the turn taint flag (including taint from included history), and the effective data policy across context, results and included history (D5, D9). Verify the 6.19 tests pass and `check-coverage.sh` is at least 80%.

## 7. Design system (IBuddyDesignSystem)

- [x] 7.1 Implement the tokens (`Spacing`, `Radius`, `Motion` with Reduce Motion fallback, semantic colors, the brand tint) and document them in the DesignSystem DocC catalog and `docs/DESIGN.md`. Verify that DocC builds with no warnings.
- [x] 7.2 Red: snapshot tests for `MessageBubble`, `StreamingText`, `Composer`, `IBCard`, `IBListRow`, `ConfirmationCard`, `EmptyState` and `MarkdownText`, in light and dark mode at default and AX3 text sizes. These cover `design-system/largest-accessibility-text-size`, `design-system/dark-appearance`, `design-system/reduce-transparency`, `design-system/reduce-motion` and `chat/list-in-an-answer`. Verify they fail because there are no reference images or components yet.
- [x] 7.3 Green: implement the components, `MarkdownText` (MarkdownUI wrapper, 50 ms re-parse throttle, partial-fence handling) and Liquid Glass on the composer with an opaque fallback. Record the reference snapshots after visual review. Verify the 7.2 tests pass.
- [x] 7.4 Red, then green: `security/remote-image-in-an-answer-is-not-loaded`. Render `MarkdownText` with a remote image while a recording `URLProtocol` is registered, then expect zero requests and the alt-text placeholder. Then install the non-fetching image provider (D9). Verify it passes.

## 8. Reference plugin: Reminders (IBuddyPluginReminders)

- [x] 8.1 Red: `reminders/list-incomplete-reminders`, `reminders/filter-by-list`, `reminders/filter-by-due-date`, `reminders/no-reminders` and `reminders/unknown-list-name`, against `FakeReminderStore`, plus `PluginContract.verify(RemindersPlugin…)`. Verify they fail.
- [x] 8.2 Green: implement `RemindersPlugin` (manifest: category, routing hints, `.reminders` permission, `cloudAllowed: true`), the `ReminderStore` protocol and `ListRemindersTool` (`.read`, trusted). Verify the 8.1 tests pass.
- [x] 8.3 Red, then green: `design-system/reminders-card-uses-shared-components`, a snapshot of `ReminderCard` in light and dark mode at default and AX3. Then implement `ReminderCard` as the plugin's `ResultRenderer`, built from `IBCard`, `IBListRow` and the typography tokens. Verify it passes.
- [x] 8.4 Red: `reminders/add-reminder-approved`, `reminders/add-reminder-denied` and `reminders/add-reminder-to-a-named-list`, run end to end through `Orchestrator` + `MockProvider` + `RecordingConfirmationPresenter`. Verify they fail.
- [x] 8.5 Green: implement `AddReminderTool` (`.write`, with a spoken-friendly `confirmationSummary` that shows the resolved due date). Verify the 8.4 tests pass.
- [x] 8.6 Red, then green: `reminders/reminders-permission-denied` and `reminders/reminders-permission-granted-on-first-use`, using `FakePermissions`. Then implement `EventKitReminderStore`, with one device test against real EventKit. Verify both pass, and `swift scripts/check-plugin-permissions.swift` passes.

## 9. UI (IBuddyUI)

- [x] 9.1 Red: `chat/streaming-answer`, `chat/stop-a-streaming-answer` and `chat/turn-fails-and-is-retried`, against `ChatModel` with `PreviewTurnRunner`. Verify they fail.
- [x] 9.2 Green: implement `PreviewTurnRunner` (`#if DEBUG`), `ChatModel` (on `TurnRunner`), `ChatView`, `QuickAskView`, `HistoryView` (including rename and delete) and `AttachmentHost`, including the generic card and `ToolAction` buttons. Verify the 9.1 tests pass and the previews render.
- [x] 9.3 Red, then green: `plugin-sdk/plugin-card-rendered` and `plugin-sdk/generic-card-fallback` (`AttachmentHost` with a fake renderer). Verify both pass.
- [x] 9.4 Red: `plugin-sdk/valid-plugin-is-listed`, `plugin-sdk/incompatible-sdk-version-is-rejected` and `plugin-composition/provider-disabled`, against `PluginsSettingsModel` built from a real `PluginCatalog` with fake plugins. Verify they fail.
- [x] 9.5 Green: implement `PluginsSettingsModel` (D14). Verify the 9.4 tests pass.
- [x] 9.6 Implement `ConfirmationSheetPresenter`, and these Settings screens:
  - Providers: on-device status and the reason it's unavailable, routing mode;
  - Plugins: on `PluginsSettingsModel`, with enable or disable, incompatible and degraded reasons, permission status with an "Open Settings" link, and the always-allow list with revoke;
  - Preferences;
  - Memory: name, home city, cloud consent.

  Add snapshot tests for each screen. Verify the snapshots pass.
- [x] 9.7 Red, then green: `design-system/send-a-message-with-voiceover` and `design-system/accessibility-audit-passes` (an XCUITest that navigates chat and Settings and runs `performAccessibilityAudit()`). Verify both pass on the pinned simulator.

## 10. App, composition root and quick actions (App/, Widgets/)

- [x] 10.1 Implement `AppEnvironment` (the only composition root: stores, registry, catalog with Reminders, orchestrator, `ConversationTurnRunner`, presenters) and `IBuddyApp` (history, chat, Settings, the deep-link router for `ibuddy://conversation/<id>` and `ibuddy://quick-ask`). Verify that the app launches in the Simulator and chats using `MockProvider` in debug builds.
- [x] 10.2 Red: these scenarios, calling `AskIBuddyIntent.perform()` with an injected environment and a fake intent confirmation presenter. Verify they fail.
  - `quick-actions/ask-from-siri`
  - `quick-actions/ask-from-shortcuts-with-a-prompt`
  - `quick-actions/ask-when-no-provider-is-available`
  - `quick-actions/siri-dismissed-mid-turn`
  - `quick-actions/add-reminder-from-siri`
  - `quick-actions/deny-from-siri`
  - `quick-actions/siri-exchange-appears-in-history`
  - `confirmations/confirm-from-siri`
- [x] 10.3 Green: implement `AskIBuddyIntent` (app target only, `ReturnsValue<String> & ProvidesDialog`, runs `ConversationTurnRunner`, cancels on dismissal) and `IntentConfirmationPresenter`. Verify the 10.2 tests pass.
- [x] 10.4 Red: `quick-actions/permission-granted-from-siri` and `quick-actions/permission-prompt-unavailable-from-siri`, using `FakePermissions` (grant in place, or never answer) and `FakeClock`. Verify they fail.
- [x] 10.5 Green: implement the in-place permission request from the intent with the 10 s wait, the "Continue in IBuddy" continuation for `.needsForeground`, and, when the app opens, requesting the permission and re-running the message (D13). Verify the 10.4 tests pass.
- [x] 10.6 Red: these scenarios, using `FakeClock`, a fake background-task source and a fake notifier. Verify they fail.
  - `quick-actions/slow-turn-hands-off`
  - `quick-actions/continue-in-ibuddy`
  - `quick-actions/handoff-completes-in-background`
  - `quick-actions/confirmation-time-does-not-count-toward-the-budget`
  - `quick-actions/confirmation-needed-after-handoff`
  - `quick-actions/handoff-interrupted-by-the-system`
- [x] 10.7 Green: implement the soft deadline (20 s) and the handoff continuation. Implement `HandoffCoordinator`, which handles the background-task assertion, the completion and "needs your confirmation" notifications, and the notification permission on the first handoff. Also implement the presenter switch in `SurfaceConfirmationPresenter`, and "Continue" from a `needsHandoff` conversation (D13). Verify the 10.6 tests pass.
- [x] 10.8 Red, then green: `quick-actions/action-button-opens-quick-ask`, as a UI test that launches with the quick-ask URL and checks that the text field is focused. Then implement `OpenQuickAskIntent` (shared with Widgets), `QuickAskControl` and `IBuddyShortcuts` (phrases). Verify that the UI test passes and the Widgets target builds.
- [ ] 10.9 Red, then green: `security/no-outbound-traffic-without-configured-services`, a test that installs a recording `URLProtocol` in `URLSessionHTTPClient`, runs a full on-device-mock turn with Reminders, and expects zero requests. Verify it passes. Also confirm `PrivacyInfo.xcprivacy` declares the required-reason APIs that are used, and that Xcode's privacy report shows no warnings.

## 11. Evals, docs and on-device verification

- [x] 11.1 Implement the `Evals/` runner (a macOS command-line tool that loads `scenarios/*.yaml` and runs them against a chosen provider), and add the scenarios "remind me to buy milk", "what's on my reminders?" and "what's due today?". Verify that the runner produces a report in `Evals/runs/` on a Mac with Apple Intelligence.
- [x] 11.2 Update `docs/WRITING_A_PLUGIN.md` to use the real Reminders code, add the DocC tutorial "Build your first plugin" to `IBuddyPluginSDK`, and update `docs/ARCHITECTURE.md` with any design deviations (ports in lower layers, `ConversationTurnRunner`, `ToolID`, handoff). Verify that DocC builds with no warnings and the tutorial's code compiles (it's extracted from the real plugin).
- 11.3 *Won't do in M0: the items without a ✅ are not part of this change.* Device checklist on the iPhone (record results in the PR):
  - chat streams on-device; ✅ 2026-12-16
  - stop works; ✅ 2026-12-16
  - "remind me to buy milk tomorrow at 9" asks for confirmation and creates the reminder in the Reminders app; ✅ 2026-12-16 (failed at first with `noDefaultList`, fixed in 4b6fe7c)
  - tapping the reminders card opens the Reminders app; ✅ 2026-12-16
  - denying creates nothing; ✅ 2026-12-16
  - with Apple Intelligence off, the unavailable reason is shown; ✅ 2026-12-16
  - the Action Button opens a new conversation with the keyboard up;
  - "Ask IBuddy to remind me to buy milk" through Siri confirms and creates the reminder without opening the app;
  - on a fresh install, "Ask IBuddy what's on my reminders" through Siri either shows the Reminders prompt in place and answers, or falls back to "Continue in IBuddy" (record which);
  - dismissing Siri mid-answer leaves a stopped exchange in history;
  - waiting longer than 20 s on a Siri confirmation, then approving, still creates the reminder;
  - a forced slow turn hands off, and the notification opens the conversation;
  - force-quitting the app during a handoff, then opening the conversation and tapping "Continue", completes it without repeating tools;
  - the Siri exchange shows up in history.

  Verify that every item passes, or has an issue filed.
- 11.4 *Deferred out of M0 (see "Later" in `docs/ROADMAP.md`).* Install through TestFlight internal testing (a manual archive and upload, per ADR 0011). Verify that the build installs from TestFlight and the 11.3 checklist passes on that build.

- [x] 11.5 Red, then green: `chat/new-conversation-shows-the-whole-thread` (`ChatModel`, plus a UI test that taps New and sends twice) and `chat/empty-new-conversation-is-not-kept`. The New button and the Quick Ask link push a new conversation onto the history stack, shown by `ChatView` like any saved one, and `QuickAskView` is removed. Verify both pass and `quick-actions/action-button-opens-quick-ask` still passes.

## 12. Definition of Done

- [x] 12.1 `openspec validate add-project-foundation --strict` passes.
- [x] 12.2 `swift scripts/check-spec-coverage.swift --change add-project-foundation --strict-orphans` reports all 133 scenarios covered, with no orphan tags.
- [x] 12.3 `scripts/check-coverage.sh 80` passes, and both packages pass `scripts/swift-test.sh`.
- [x] 12.4 `swift format lint --recursive --strict`, `swiftlint lint --strict`, `swift scripts/check-architecture.swift` and `swift scripts/check-plugin-permissions.swift` are clean.
- [x] 12.5 The DocC build has no warnings for Core, PluginSDK and DesignSystem.
- [x] 12.6 The docs are updated (ARCHITECTURE, DESIGN, WRITING_A_PLUGIN, ROADMAP status "M0 ✅"). There's an ADR for any decision that changed during implementation (for example, the D3 fallback if the spike failed, or the D13 permission fallback if task 1.2 changed it).
- [x] 12.7 The UI quality bar is met: snapshots and the accessibility audit pass, and VoiceOver was checked by hand on the device.
- [ ] 12.8 The `swift-architect`, `security-reviewer` and `test-reviewer` agents have reviewed the change, and all their blockers are resolved.
- [ ] 12.9 CI is green on the PR (checks, package tests and coverage, docs, app).

## Workflow follow-up

- Archive with `/openspec-archive-change add-project-foundation` after the PR is approved. Check that `openspec/specs/` contains the 14 capabilities and that `check-spec-coverage` still passes against the archived specs.
- Write the M1 proposals (`add-openai-compatible-provider`, `add-anthropic-provider`), including the per-source "Never / Ask me / Allow" setting for restricted data.
