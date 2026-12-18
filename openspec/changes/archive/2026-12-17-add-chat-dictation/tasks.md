# Tasks

Every scenario id below is `dictation/<slug>`. The change is applied in three phases ([ADR 0014](../../../docs/decisions/0014-try-on-device-before-tests.md)):

1. **Build** (sections 1 to 5): implement. Run `swift build` and only the tests for the code you touched (`scripts/swift-test.sh <package> --filter <Name>`). The only tests written here cover behavior nobody can check by hand: text joining, the privacy and routing scenarios, timing races, and the existing permission routing.
2. **Try it** (section 6): install on the iPhone, go through the checklist, and **stop until the person says it works**.
3. **Lock in** (sections 7 and 8): write the remaining `@Test(.spec("dictation/<slug>"))` tests and snapshots with the `tdd-scenario` skill, show each one fails with the change undone, then run every gate once.

## 1. Build: Core (IBuddyCore), the contract and the text joining

- [x] 1.1 Add `DictationInsertion` (pure, Foundation only) and the value types `DictationEvent`, `DictationError`, `DictationLanguage` (wraps `Locale`, with its name in the app's language and its own name) and `DictationInstallState`. Add the `DictationService` protocol with DocC comments. Verify `swift build` passes and `swift scripts/check-architecture.swift` is clean.
- [x] 1.2 Test `DictationInsertion.join`, which nobody can check by hand across every case: `dictation/dictation-inserts-at-the-cursor-with-a-joining-space`, `dictation/dictation-replaces-a-selection` and `dictation/no-joining-space-for-japanese`, plus untagged unit tests for brackets and quotes before the cursor, a letter or digit after it, empty text, emoji, and each of `zh yue th lo km my`. Show each fails with the join logic undone, then passes. Run only these tests.
- [x] 1.3 Add `FakeDictationService` to `IBuddyTestSupport`: scripted provisional, settled, level and interrupted events, install states, a download that reports progress or fails, an offline switch, and a record of `start`, `finish` and `cancel` calls. Previews use it. Verify with one untagged test that drives each script.

## 2. Build: Services (IBuddyServices), preferences and permissions

- [x] 2.1 Add `recentDictationLocales` to `UserPreferences` (key `dictation.recentLocales`, capped at 4, changed under `listsLock`) and the `DictationLanguageMemory` protocol it conforms to. Add untagged tests for the race only a test can show: two concurrent changes not losing each other. Run only them.
- [x] 2.2 Add `SpeechPermissionAdapter` (`AVAudioApplication` for the microphone, `SFSpeechRecognizer.requestAuthorization` for speech) as dictation's own broker (the plugins' broker keeps `EventKitPermissionAdapter` alone). Add an untagged test that the speech adapter answers only for the microphone and speech. Run them and the existing permission tests only.
- [x] 2.3 Add `SpeechAnalyzerDictationService`: `SpeechTranscriber` with `.volatileResults` and a `DictationTranscriber` fallback, language assets through `AssetInventory`, the microphone converted to the analyzer's format, the audio level, `AVAudioSession` interruptions, and one silent restart on a route change. Verify `swift build` passes for iOS and macOS.

## 3. Build: Design system (IBuddyDesignSystem), the composer and its parts

Follow the `ui-component` skill for structure. Tokens only, no new glass, previews driven by fakes. Snapshots are recorded in Lock in, once the look is approved.

- [x] 3.1 Add `ComposerDictation` and its state, and extend `Composer` with the mic, the done control, the two-row layout, and `TextField(text:selection:)` reporting the last selection. With no `ComposerDictation`, the composer is unchanged. Verify the existing composer snapshots still pass without being re-recorded (run only those).
- [x] 3.2 Add the mic next to send, hidden on an unsupported device.
- [x] 3.3 Add `DictationTranscript` (settled `.primary`, provisional `.secondary`, cross-fade through `Motion`, scrolling pinned to the bottom after six lines, "Listening…" when empty).
- [x] 3.4 Add `DictationLevelMeter`, which follows the voice and is still under Reduce Motion.
- [x] 3.5 Add `LanguageChip` (full name and short code) and `ComposerNotice` (permission, offline, download failed, stopped, failed).
- [x] 3.6 Add labels, hints and Voice Control names for the mic, done, cancel and language controls, and the `composer.dictate*`, `composer.listening`, `composer.language.*` and `composer.notice.dismiss` strings to the DesignSystem catalog.

## 4. Build: UI (IBuddyUI), the model and the picker

- [x] 4.1 Implement `DictationModel`'s state machine (`unavailable`, `idle`, `preparing`, `listening`, `finishing`, `notice`) and the single commit step, covering tapping the text, interruptions, going to the background, recognizer failure, long silence and pauses. Add untagged tests, with `FakeDictationService` and a fake clock, for the timing races nobody can reproduce by hand: settled text is never duplicated by a late correction, and provisional text is kept as it stands after the one-second wait. Run only them.
- [x] 4.2 Make send while listening send everything, keep dictation running while an answer streams and when it is stopped. `ChatModel` itself must not change.
- [x] 4.3 Add the default language (keyboard, then preferred languages), the fallback when a language is no longer supported, and changing language while listening.
- [x] 4.4 Add the download flow: waiting for a download, cancelling the wait, offline, and a failed download.
- [x] 4.5 Test what nobody can see on the device: `dictation/nothing-is-sent-or-saved-while-dictating` (the fake runner and store see no calls, and no audio is kept) and `dictation/sent-dictation-follows-the-same-routing-as-typed-text` (the same request as typed text). Show each fails with the change undone, then passes. Run only them.
- [x] 4.6 Wait for VoiceOver's announcement to finish before capture starts, through an injected announcer, and don't announce provisional updates.
- [x] 4.7 Add `DictationLanguagePicker` (Recent on top, one list sorted by name with the region, the language's own name as a second line, search over both names and the code, the download mark) and the quick menu on a long-press of the mic.
- [x] 4.8 Wire `DictationModel` and the picker into `ChatView`, add the strings to the IBuddyUI catalog, and add previews for idle, listening, preparing and each notice. Verify the previews render.

## 5. Build: App (composition root)

- [x] 5.1 Build `SpeechAnalyzerDictationService` and the composite permission adapter in `AppEnvironment`, pass them through `ConversationScreen` to `ChatView`, and add `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` to `Info.plist`. Verify the app builds and installs on the iPhone.

## 6. Try it (the person, on an iPhone with the iOS 26 speech assets). Stop here until they approve

- [x] 6.1 Go through the checklist. Anything that isn't right goes back to Build, with the spec updated if the behavior changed.
  - the mic shows next to send, and live text appears while speaking ("Listening…" before anything is heard), with the level meter following the voice;
  - dictate in English and in Portuguese (Brazil), and switch language in the middle of a message, from the chip and from a long-press on the mic;
  - search the language list, check Recent on top and the download marks; pick a language that isn't installed and watch it download and start by itself; cancel a download wait;
  - edit the text, then dictate again at the middle of it and over a selection;
  - tap the text to end listening; stay silent for a long time, and pause briefly without it ending;
  - send while listening, and dictate while an answer streams and after stopping it;
  - take a phone call, invoke Siri and go to the background while listening, and check that the text is kept;
  - turn airplane mode on and pick an uninstalled language;
  - deny the microphone, then follow "Open Settings";
  - use VoiceOver (no self-transcription), Voice Control, the largest text size and Reduce Motion, in light and dark;
  - relaunch and check that the language and the recent list (last four) are remembered.

## 7. Lock in (only after 6.1 is approved, skill `tdd-scenario`)

For each task: write the tagged tests, run only them, and show each fails with the production change undone.

- [x] 7.1 `dictation/recent-languages-are-remembered` and `dictation/recent-languages-keep-the-last-four`, with untagged tests for de-duplication and moving a repeated language to the front.
- [x] 7.2 `dictation/first-tap-asks-for-permission` and `dictation/microphone-denied` against a `SystemPermissionsBroker` over a fake speech adapter, with an untagged test that either of `.microphone` and `.speech` being denied is reported as denied.
- [x] 7.3 A `SpeechAnalyzerDictationService` integration test that is skipped when the locale or the assets aren't available: it feeds a bundled audio clip and expects settled text.
- [x] 7.4 `dictation/mic-is-shown-next-to-send` and `dictation/mic-hidden-on-unsupported-device` as component tests and snapshots (idle empty, idle with text, light and dark, default and `.accessibility3`).
- [x] 7.5 `dictation/live-text-while-speaking` and `dictation/nothing-heard-yet` with `DictationTranscript`, and snapshots for listening with short text, six lines and overflow.
- [x] 7.6 `dictation/level-meter-follows-the-voice` and `dictation/reduce-motion-makes-the-meter-still` with `DictationLevelMeter`.
- [x] 7.7 Snapshots for `LanguageChip` (full name and short code) and each `ComposerNotice` (permission, offline, download failed, stopped, failed), in light and dark at both text sizes.
- [x] 7.8 `dictation/largest-text-size-and-reduce-motion` (listening, `.accessibility3`, Reduce Motion, light and dark) and `dictation/controls-are-labelled` (labels, hints and Voice Control names for the mic, done, cancel and language controls).
- [x] 7.9 Against `DictationModel` with `FakeDictationService` and a fake clock: `dictation/tapping-the-text-ends-listening`, `dictation/interruption-keeps-the-text`, `dictation/going-to-the-background-keeps-the-text`, `dictation/recognizer-failure-keeps-the-text`, `dictation/long-silence-ends-listening` and `dictation/pauses-do-not-end-listening`. (`dictation/live-text-while-speaking` is also checked here, against the model.)
- [x] 7.10 `dictation/send-while-listening-sends-everything`, `dictation/dictating-while-an-answer-streams` and `dictation/stopping-the-answer-keeps-listening`, against `DictationModel` and `ChatModel` together.
- [x] 7.11 `dictation/default-language-follows-the-keyboard`, `dictation/default-language-falls-back-to-preferred-languages`, `dictation/language-no-longer-supported` and `dictation/changing-language-while-listening`.
- [x] 7.12 `dictation/language-needs-a-download`, `dictation/cancel-the-download-wait`, `dictation/offline-download` and `dictation/download-fails`.
- [x] 7.13 `dictation/voiceover-doesn-t-hear-itself`, with an injected announcer that reports when its announcement finishes. Capture must not start before that, and provisional updates must not be announced.
- [x] 7.14 `dictation/quick-menu-on-long-press`, `dictation/search-the-language-list` and `dictation/languages-needing-a-download-are-marked` with `DictationLanguagePicker`, and snapshots in light and dark at both text sizes.
- [x] 7.15 The `ChatView` snapshots pass, re-recorded only where the approved design changed them.
- [x] 7.16 Add a launch argument that installs a scripted `FakeDictationService`, and an XCUITest that dictates, taps the text, edits, dictates again and sends. Run `performAccessibilityAudit()` on the chat screen while listening.
- [x] 7.17 Document the new components in the DocC catalog and in `docs/DESIGN.md`.

## 8. Definition of Done (one final pass)

- [x] 8.1 `openspec validate add-chat-dictation --strict` passes.
- [x] 8.2 `swift scripts/check-spec-coverage.swift --change add-chat-dictation --strict-orphans` reports all 38 scenarios covered, with no orphan tags.
- [x] 8.3 Both packages pass `scripts/swift-test.sh`, `scripts/check-coverage.sh 80` passes, and `xcodebuild test` passes on the pinned simulator (`AppSmokeTests`, the XCUITest, the accessibility audit and the snapshots).
- [x] 8.4 `swift format lint --recursive --strict`, `swiftlint lint --strict`, `swift scripts/check-architecture.swift` and `swift scripts/check-plugin-permissions.swift` are clean, and the DocC build has no warnings.
- [x] 8.5 The docs are updated: `docs/ARCHITECTURE.md` (the dictation service), `docs/DESIGN.md` (the new components) and `docs/ROADMAP.md` (this change before M1, and a note that M13 reuses `DictationService`).
- [x] 8.6 The UI quality bar is met: light and dark mode, the full Dynamic Type range, VoiceOver, Reduce Motion and Reduce Transparency, snapshots, previews and the accessibility audit.
- [x] 8.7 The `swift-architect`, `security-reviewer` and `test-reviewer` agents have reviewed the change, and all their blockers are resolved.

## Workflow follow-up

- Archive with `/openspec-archive-change add-chat-dictation` after review. If `add-project-foundation` has been archived by then, consider moving the composer requirements into `design-system`.
- M13 `add-voice-quick-ask` reuses `DictationService`, so its proposal should start from it.
