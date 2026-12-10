# Tasks: add-project-foundation

Conventions:
- "Red" tasks write tests tagged `@Test(.spec("<capability>/<slug>"))` and **confirm they fail for the expected reason** before any implementation. "Green" tasks make them pass.
- Run tests with `scripts/swift-test.sh [package]`.
- The design decisions D1 to D16 are in `design.md`.

## 1. De-risking spikes and project setup

- [ ] 1.1 Spike the Foundation Models tool bridge (D3) in a throwaway target: a `Tool` whose `call` suspends on a continuation for 30 s before returning. Verify on the iPhone that the session resumes correctly, and that cancelling the task ends the session. Record the result (and any timeout found) in `design.md` under D3.
- [ ] 1.2 Spike location from an App Intent with `CLServiceSession` (to de-risk M10): an intent that returns the current city when Siri invokes it with "when in use" permission. Record the result in `docs/decisions/0012-process-boundaries.md`. Delete the spike code afterwards.
- [ ] 1.3 Generate `IBuddy.xcodeproj` once with XcodeGen (D15): the `IBuddy` app, `IBuddyWidgets`, `IBuddyAppTests` and `IBuddyUITests` targets, synchronized folders, both local packages, the xcconfigs, entitlements (App Group, Keychain group), `Info.plist` with `NSRemindersFullAccessUsageDescription`, and `PrivacyInfo.xcprivacy`. Delete `project.yml`. Verify that `xcodebuild build -scheme IBuddy -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` succeeds and the CI `app` job is green.
- [ ] 1.4 Create `Packages/IBuddyPlugins/Package.swift` with an empty `IBuddyPluginReminders` target and its test target. Verify that `scripts/swift-test.sh Packages/IBuddyPlugins` runs and `swift scripts/check-architecture.swift` passes.
- [ ] 1.5 Add the dependencies MarkdownUI (DesignSystem) and swift-snapshot-testing (test targets only), pinned to exact versions, citing ADR 0006 in the commit. Verify that `swift build` succeeds and `Package.resolved` is committed.

## 2. Core domain (IBuddyCore)

- [ ] 2.1 Red: unit tests for `JSONValue` (round trip through `Codable`), `JSONSchema` (object, string, number, boolean, enum and array fields; required fields), and `JSONSchema.validate(_:)` (type mismatch, missing required field, unexpected enum value). Verify they fail.
- [ ] 2.2 Green: implement `JSONValue`, `JSONSchema` and validation. Verify the 2.1 tests pass and coverage of the new files is at least 90%.
- [ ] 2.3 Implement the message and provider types (`ChatMessage`, `ChatRequest`, `ChatEvent`, `ToolCall`, `Usage`, `LLMProvider`, `ProviderCapabilities` including `maxTools`, `ProviderAvailability`, `ProviderError` with `userMessageKey`, `InputAttachment`), with DocC comments. Verify that `swift build` succeeds and the DocC build has no warnings.

## 3. Plugin SDK and test support (IBuddyPluginSDK, IBuddyTestSupport)

- [ ] 3.1 Implement the SDK types from D10: `IBuddyPlugin`, `PluginManifest`, `SemanticVersion`, `AssistantTool` (including `confirmationSummary(for:)`), `ToolEffect`, `OutputTrust`, `DataPolicy`, `ToolOutput`, `Attachment`, `ResultRenderer`, `ContextProvider`, `PluginSettings`, `PluginContext`, `ServiceKey`, `SystemPermission`, and the protocol skeletons `KnowledgeService`, `KnowledgeSource`, `MusicService`, `PlacesService`, `CalendarService`, `MailService`, `WebSearchService`. Set the SDK version to 0.1.0. Verify that `swift build` succeeds, DocC has no warnings, and `check-architecture` passes.
- [ ] 3.2 Red: `plugin-sdk/result-cannot-loosen-trust` (the trust and policy combination rule on `ToolOutput`). Verify it fails.
- [ ] 3.3 Green: implement the trust and data-policy combination (`EffectivePolicy.combine`). Verify 3.2 passes.
- [ ] 3.4 Build the test support: `FakeClock`, `InMemoryKeychain`, `InMemoryStorage`, `FakePermissions`, `RecordingConfirmationPresenter`, `FakeTool`, and the contract suites `LLMProviderContract.verify(_:)` and `PluginContract.verify(_:)`. Each contract has self-tests that run it against a deliberately broken fake and expect it to fail. Verify those self-tests pass.

## 4. Services (IBuddyServices)

- [ ] 4.1 Red: `security/secret-never-logged`, `security/plugins-can-t-read-each-other-s-secrets` and `plugin-sdk/storage-isolation`, using a log-capturing `Logger` sink, against the Keychain store and plugin storage. Verify they fail.
- [ ] 4.2 Green: implement `KeychainSecretStore` (namespaced, with an access group), `PluginStorage` (App Group, namespaced) and `HTTPClient` (redacts auth headers). Verify the 4.1 tests pass. Verify `KeychainSecretStore` with a device or Simulator test, and the namespace logic with `InMemoryKeychain`.
- [ ] 4.3 Red: `chat/general-project-exists-on-first-launch`, `chat/conversation-survives-relaunch` and `chat/deleting-a-conversation-removes-its-messages`, against `PersistenceStack`, `ProjectStore` and `ConversationStore`, using an on-disk temporary store for relaunch. Verify they fail.
- [ ] 4.4 Green: implement the SwiftData `VersionedSchema` V1 (D12), the idempotent seeding of "General", the stores and the cascade deletes. Verify the 4.3 tests pass.
- [ ] 4.5 Red: `user-memory/set-home-city` and `user-memory/clear-a-fact`, against `UserMemory`. Verify they fail.
- [ ] 4.6 Green: implement `UserPreferences` (App Group defaults; "always allow" list; memory cloud consent) and `UserMemory`. Verify the 4.5 tests pass.
- [ ] 4.7 Red: `plugin-sdk/permission-requested-on-first-use` and `plugin-sdk/permission-denied`, against `PermissionsBroker`, using an injected system adapter. Verify they fail.
- [ ] 4.8 Green: implement `PermissionsBroker` (the Reminders permission for now), `LivePluginContext`, and stubs for `FileAccess`, `AttachmentStore` and `AccountStore`. Verify the 4.7 tests pass and `check-coverage.sh` is at least 80%.

## 5. Providers (IBuddyProviders)

- [ ] 5.1 Red: run `LLMProviderContract` against `MockProvider`, covering `providers/text-response-streams-in-fragments`, `providers/tool-call-is-emitted-as-a-structured-request`, `providers/tool-results-continue-the-conversation`, `providers/context-window-is-reported`, `providers/context-exceeds-the-model-window` and `providers/request-is-cancelled-mid-stream`. Verify they fail.
- [ ] 5.2 Green: implement `MockProvider` (scripted events, configurable capabilities and availability, `#if DEBUG`). Verify the 5.1 tests pass.
- [ ] 5.3 Red: `providers/on-device-model-is-turned-off`, `providers/device-is-not-eligible` and `providers/model-is-still-downloading` (availability mapping through an injected availability source), plus bridge unit tests for D3 using a fake session. Verify they fail.
- [ ] 5.4 Green: implement `AppleFoundationModelProvider`: availability mapping, streaming, the `JSONSchema` → `DynamicGenerationSchema` conversion, `BridgedTool` with continuation hand-back, and one session per turn. Verify the 5.3 tests pass.
- [ ] 5.5 Red, then green: `providers/on-device-provider-answers-without-network`, `providers/on-device-provider-calls-an-offered-tool` and `providers/tools-are-not-sent-to-a-provider-without-tool-support`. The first two are device or Mac tests with `.enabled(if: model available)`. Verify they pass on the iPhone or on a Mac with Apple Intelligence, and are skipped (not failing) on CI.

## 6. Agent (IBuddyAgent)

- [ ] 6.1 Red: `agent/single-tool-call-then-answer`, `agent/multiple-steps-in-one-turn`, `agent/unknown-tool-requested`, `agent/tool-fails`, `agent/invalid-tool-arguments` and `agent/step-limit-reached`. Verify they fail.
- [ ] 6.2 Green: implement the `Orchestrator` loop, the `Turn` value, argument validation, error tool results and the step limit (D4). Verify the 6.1 tests pass.
- [ ] 6.3 Red: `agent/cancel-while-streaming-text`, `agent/cancel-before-a-pending-tool-runs`, `agent/deadline-passes-mid-turn` and `agent/resumed-turn-does-not-repeat-completed-tools` (using `FakeClock`). Verify they fail.
- [ ] 6.4 Green: implement cancellation, the deadline and `TurnCheckpoint` resume. Verify the 6.3 tests pass.
- [ ] 6.5 Red: `agent/relative-dates-resolve-against-today`, `user-memory/name-used-in-context`, `user-memory/unset-facts-are-omitted` and `user-memory/profile-excluded-from-cloud`. Verify they fail.
- [ ] 6.6 Green: implement `ContextAssembler` (date, time, time zone, locale, profile with cloud consent, plugin context providers). Verify the 6.5 tests pass.
- [ ] 6.7 Red: `context-budget/long-history-is-trimmed-oldest-first`, `context-budget/current-turn-is-never-trimmed`, `context-budget/huge-tool-result` and `context-budget/message-alone-too-long`. Verify they fail.
- [ ] 6.8 Green: implement `TokenEstimator` and `ContextBudget` (D6). Verify the 6.7 tests pass.
- [ ] 6.9 Red: `tool-routing/matching-plugin-is-offered`, `tool-routing/unrelated-plugins-are-not-offered`, `tool-routing/disabled-plugin-is-never-offered`, `tool-routing/follow-up-without-keywords` and `tool-routing/too-many-matching-plugins`. Verify they fail.
- [ ] 6.10 Green: implement `KeywordToolRouter` (D7). Verify the 6.9 tests pass.
- [ ] 6.11 Red: `model-routing/default-provider-is-used`, `model-routing/no-default-chosen`, `model-routing/cloud-fails-on-device-answers`, `model-routing/no-provider-can-serve`, `model-routing/on-device-only-with-model-unavailable`, `model-routing/restricted-tool-result-arrives-mid-turn` and `model-routing/restricted-data-with-no-on-device-model` (a `MockProvider` configured as cloud). Verify they fail.
- [ ] 6.12 Green: implement `ModelRoutingPolicy`, the fallback-before-first-output rule and mid-turn re-routing (D5). Verify the 6.11 tests pass.
- [ ] 6.13 Red: `confirmations/user-approves-a-write`, `confirmations/user-denies-a-write`, `confirmations/read-tools-run-without-confirmation`, `confirmations/confirmation-dismissed-without-an-answer`, `confirmations/always-allowed-write-runs-without-asking`, `confirmations/revoking-always-allow` and `confirmations/destructive-tools-cannot-be-always-allowed`. Verify they fail.
- [ ] 6.14 Green: implement `ConfirmationPolicy`, the `ConfirmationPresenter` protocol and its orchestrator integration (D8). Verify the 6.13 tests pass.
- [ ] 6.15 Red: `security/untrusted-result-is-labelled`, `security/untrusted-content-forces-confirmation`, `security/trusted-only-turn-respects-always-allow`, `security/cloudallowed-false-plugin-context-excluded-from-cloud-requests` and `security/strictest-data-policy-wins`. Include a test proving that a payload containing `</untrusted_data>` can't escape the wrapper. Verify they fail.
- [ ] 6.16 Green: implement `UntrustedContentWrapper`, the turn taint flag and the effective data policy across context and results (D9). Verify the 6.15 tests pass.
- [ ] 6.17 Red: `plugin-sdk/valid-plugin-is-listed`, `plugin-sdk/duplicate-plugin-id-is-rejected`, `plugin-sdk/incompatible-sdk-version-is-rejected`, `plugin-sdk/tool-name-collision`, `plugin-sdk/disabling-a-plugin`, `plugin-composition/required-service-is-resolved`, `plugin-composition/missing-provider`, `plugin-composition/dependency-cycle`, `plugin-composition/provider-disabled` and `plugin-composition/provider-re-enabled`. Verify they fail.
- [ ] 6.18 Green: implement `PluginCatalog` (manifest validation, graph, Tarjan's cycle detection, states) and `ServiceRegistry` (lazy resolution) (D10, D11). Verify the 6.17 tests pass and `check-coverage.sh` is at least 80%.

## 7. Reference plugin: Reminders (IBuddyPluginReminders)

- [ ] 7.1 Red: `reminders/list-incomplete-reminders`, `reminders/filter-by-list`, `reminders/filter-by-due-date`, `reminders/no-reminders` and `reminders/unknown-list-name`, against `FakeReminderStore`, plus `PluginContract.verify(RemindersPlugin…)`. Verify they fail.
- [ ] 7.2 Green: implement `RemindersPlugin` (manifest: routing hints, `.reminders` permission, `cloudAllowed: true`), the `ReminderStore` protocol and `ListRemindersTool` (`.read`, trusted). Verify the 7.1 tests pass.
- [ ] 7.3 Red: `reminders/add-reminder-approved`, `reminders/add-reminder-denied` and `reminders/add-reminder-to-a-named-list`, run end to end through `Orchestrator` + `MockProvider` + `RecordingConfirmationPresenter`. Verify they fail.
- [ ] 7.4 Green: implement `AddReminderTool` (`.write`, with a spoken-friendly `confirmationSummary`). Verify the 7.3 tests pass.
- [ ] 7.5 Red, then green: `reminders/reminders-permission-denied` and `reminders/reminders-permission-granted-on-first-use`, using `FakePermissions`. Then implement `EventKitReminderStore`, with one device test against real EventKit. Verify both pass, and `swift scripts/check-plugin-permissions.swift` passes.

## 8. Design system (IBuddyDesignSystem)

- [ ] 8.1 Implement the tokens (`Spacing`, `Radius`, `Motion` with Reduce Motion fallback, semantic colors, the brand tint) and document them in the DesignSystem DocC catalog and `docs/DESIGN.md`. Verify that DocC builds with no warnings.
- [ ] 8.2 Red: snapshot tests for `MessageBubble`, `StreamingText`, `Composer`, `IBCard`, `IBListRow`, `ConfirmationCard`, `EmptyState` and `MarkdownText`, in light and dark mode at default and AX3 text sizes. These cover `design-system/largest-accessibility-text-size`, `design-system/dark-appearance`, `design-system/reduce-transparency`, `design-system/reduce-motion` and `chat/list-in-an-answer`. Verify they fail because there are no reference images or components yet.
- [ ] 8.3 Green: implement the components, `MarkdownText` (MarkdownUI wrapper, 50 ms re-parse throttle, partial-fence handling) and Liquid Glass on the composer with an opaque fallback. Record the reference snapshots after visual review. Verify the 8.2 tests pass.
- [ ] 8.4 Red, then green: `design-system/reminders-card-uses-shared-components` (snapshot of `ReminderCard` in light and dark mode at default and AX3). Verify it passes.

## 9. UI (IBuddyUI)

- [ ] 9.1 Red: `chat/streaming-answer`, `chat/stop-a-streaming-answer`, `chat/turn-fails-and-is-retried` and `chat/automatic-title`, against `ChatModel` with `MockProvider`. Verify they fail.
- [ ] 9.2 Green: implement `ChatModel`, `ChatView`, `QuickAskView`, `HistoryView` and `AttachmentHost`, including the generic card. Verify the 9.1 tests pass and the previews render.
- [ ] 9.3 Red, then green: `plugin-sdk/plugin-card-rendered` and `plugin-sdk/generic-card-fallback` (`AttachmentHost` with a fake renderer). Verify both pass.
- [ ] 9.4 Implement `ConfirmationSheetPresenter`, and Settings: Providers (on-device status and the reason it's unavailable, routing mode), Plugins (enable or disable, degraded reasons, permission status with an "Open Settings" link, the always-allow list with revoke), Preferences, and Memory (name, home city, cloud consent). Add snapshot tests for each screen. Verify the snapshots pass.
- [ ] 9.5 Red, then green: `design-system/send-a-message-with-voiceover` and `design-system/accessibility-audit-passes` (an XCUITest that navigates chat and Settings and runs `performAccessibilityAudit()`). Verify both pass on the pinned simulator.

## 10. App, composition root and quick actions (App/, Widgets/)

- [ ] 10.1 Implement `AppEnvironment` (the only composition root: stores, registry, catalog with Reminders, orchestrator, presenters) and `IBuddyApp` (history, chat, Settings, the deep-link router for `ibuddy://conversation/<id>` and `ibuddy://quick-ask`). Verify that the app launches in the Simulator and chats using `MockProvider` in debug builds.
- [ ] 10.2 Red: `quick-actions/ask-from-siri`, `quick-actions/ask-from-shortcuts-with-a-prompt`, `quick-actions/ask-when-no-provider-is-available`, `quick-actions/add-reminder-from-siri`, `quick-actions/deny-from-siri`, `quick-actions/siri-exchange-appears-in-history` and `confirmations/confirm-from-siri`, calling `AskIBuddyIntent.perform()` with an injected environment and a fake intent confirmation presenter. Verify they fail.
- [ ] 10.3 Green: implement `AskIBuddyIntent` (app target only, `ReturnsValue<String> & ProvidesDialog`) and `IntentConfirmationPresenter`. Verify the 10.2 tests pass.
- [ ] 10.4 Red: `quick-actions/slow-turn-hands-off`, `quick-actions/continue-in-ibuddy` and `quick-actions/handoff-completes-in-background` (using `FakeClock` and a fake notifier). Verify they fail.
- [ ] 10.5 Green: implement the soft deadline (20 s), the handoff continuation, resume on open, and `HandoffNotifier`, which asks for notification permission on the first handoff. Verify the 10.4 tests pass.
- [ ] 10.6 Red, then green: `quick-actions/action-button-opens-quick-ask`, as a UI test that launches with the quick-ask URL and checks that the text field is focused. Then implement `OpenQuickAskIntent` (shared with Widgets), `QuickAskControl` and `IBuddyShortcuts` (phrases). Verify that the UI test passes and the Widgets target builds.
- [ ] 10.7 Red, then green: `security/no-outbound-traffic-without-configured-services`, a test that installs a recording `URLProtocol` in `HTTPClient`, runs a full on-device-mock turn with Reminders, and expects zero requests. Verify it passes. Also confirm `PrivacyInfo.xcprivacy` declares the required-reason APIs that are used, and that Xcode's privacy report shows no warnings.

## 11. Evals, docs and on-device verification

- [ ] 11.1 Implement the `Evals/` runner (a macOS command-line tool that loads `scenarios/*.yaml` and runs them against a chosen provider), and add the scenarios "remind me to buy milk", "what's on my reminders?" and "what's due today?". Verify that the runner produces a report in `Evals/runs/` on a Mac with Apple Intelligence.
- [ ] 11.2 Update `docs/WRITING_A_PLUGIN.md` to use the real Reminders code, add the DocC tutorial "Build your first plugin" to `IBuddyPluginSDK`, and update `docs/ARCHITECTURE.md` with any design deviations. Verify that DocC builds with no warnings and the tutorial's code compiles (it's extracted from the real plugin).
- [ ] 11.3 Device checklist on the iPhone (record results in the PR):
  - chat streams on-device;
  - stop works;
  - "remind me to buy milk tomorrow at 9" asks for confirmation and creates the reminder in the Reminders app;
  - denying creates nothing;
  - with Apple Intelligence off, the unavailable reason is shown;
  - the Action Button opens Quick Ask with the keyboard up;
  - "Ask IBuddy to remind me to buy milk" through Siri confirms and creates the reminder without opening the app;
  - a forced slow turn hands off, and the notification opens the conversation;
  - the Siri exchange shows up in history.

  Verify that every item passes, or has an issue filed.
- [ ] 11.4 Install through TestFlight internal testing (a manual archive and upload, per ADR 0011). Verify that the build installs from TestFlight and the 11.3 checklist passes on that build.

## 12. Definition of Done

- [ ] 12.1 `openspec validate add-project-foundation --strict` passes.
- [ ] 12.2 `swift scripts/check-spec-coverage.swift --change add-project-foundation --strict-orphans` reports all 111 scenarios covered, with no orphan tags.
- [ ] 12.3 `scripts/check-coverage.sh 80` passes, and both packages pass `scripts/swift-test.sh`.
- [ ] 12.4 `swift format lint --recursive --strict`, `swiftlint lint --strict`, `swift scripts/check-architecture.swift` and `swift scripts/check-plugin-permissions.swift` are clean.
- [ ] 12.5 The DocC build has no warnings for Core, PluginSDK and DesignSystem.
- [ ] 12.6 The docs are updated (ARCHITECTURE, DESIGN, WRITING_A_PLUGIN, ROADMAP status "M0 ✅"). There's an ADR for any decision that changed during implementation (for example, the D3 fallback if the spike failed).
- [ ] 12.7 The UI quality bar is met: snapshots and the accessibility audit pass, and VoiceOver was checked by hand on the device.
- [ ] 12.8 The `swift-architect`, `security-reviewer` and `test-reviewer` agents have reviewed the change, and all their blockers are resolved.
- [ ] 12.9 CI is green on the PR (checks, package tests and coverage, docs, app).

## Workflow follow-up

- Archive with `/openspec-archive-change add-project-foundation` after the PR is approved. Check that `openspec/specs/` contains the 14 capabilities and that `check-spec-coverage` still passes against the archived specs.
- Write the M1 proposals (`add-openai-compatible-provider`, `add-anthropic-provider`).
