# Design

## Context

See [proposal.md](proposal.md) for why, and [specs/dictation/spec.md](specs/dictation/spec.md) for the behavior.

Where the code is today:

- The composer is `Composer` in `IBuddyDesignSystem`: a vertical `TextField` (1 to 6 lines) and a circular send/stop button on one `ibSurface` (Liquid Glass). `ChatView` pins it with `safeAreaInset`, and the text lives in `ChatModel.draft`.
- `SystemPermission` already has `.microphone` and `.speech`, and `SystemPermissionsBroker` already asks through a `SystemPermissionAdapter`. The only adapter today is `EventKitPermissionAdapter`.
- `UserPreferences` (app group `UserDefaults`) holds settings and guards list changes with a lock.
- `AppEnvironment` is the composition root. `ConversationScreen` builds the `ChatModel` and the `ChatView`.
- The deployment target is iOS 26, which has `SpeechAnalyzer`, `SpeechTranscriber`, `DictationTranscriber` and `AssetInventory`.

## Goals / Non-Goals

**Goals:**

- Live, on-device dictation in the composer in any locale `SpeechTranscriber` supports, with the language choice remembered.
- A `DictationService` in `IBuddyCore` that a later voice Quick Ask (M13) can reuse unchanged.
- Everything testable without a microphone: the model, the text joining and the language rules run against a fake service and a fake clock.
- The composer looks and behaves exactly as today when no dictation is passed in.

**Non-Goals:**

- Text-to-speech, hold-to-talk, automatic language detection, or storing audio (see the proposal's out-of-scope list).
- Changing `IBuddyPluginSDK`'s public API. `SystemPermission` already has `.microphone` and `.speech`, so there is **no SDK change and no semver impact**.

## Decisions

### Layers and modules

Each new type is in the lowest layer that can hold it. All of it follows the layer rules in AGENTS.md.

| Module | New | Imports |
|---|---|---|
| `IBuddyCore` | `DictationService` protocol; `DictationEvent`, `DictationError`, `DictationLanguage`, `DictationInstallState`; `DictationInsertion` (pure text joining) | Foundation only |
| `IBuddyServices` | `SpeechAnalyzerDictationService`; `SpeechPermissionAdapter` (dictation's own broker); `recentDictationLocales` in `UserPreferences` | Core, PluginSDK, Speech, AVFAudio |
| `IBuddyDesignSystem` | `ComposerDictation` (state and actions as plain values), `DictationTranscript`, `DictationLevelMeter`, `LanguageChip`, `ComposerNotice`; `Composer` takes an optional `ComposerDictation` | SwiftUI only |
| `IBuddyUI` | `DictationModel`, `DictationLanguagePicker`, wiring in `ChatView` | Agent, PluginSDK, DesignSystem, Services (never Providers) |
| `IBuddyTestSupport` | `FakeDictationService` | Core |
| `App` | builds the service and the permission adapter in `AppEnvironment`; passes them down through `ConversationScreen`; `Info.plist` keys | everything |

`DictationService` sits in `IBuddyCore`, not `IBuddyServices`, so that Core-level code (and M13's voice Quick Ask) can depend on the protocol without importing Speech.

### The service contract

```
protocol DictationService: Sendable {
    var isAvailable: Bool { get async }                          // on-device transcription possible
    func supportedLanguages() async -> [DictationLanguage]       // every locale the device supports
    func installState(of: DictationLanguage) async -> DictationInstallState   // .installed / .notInstalled / .unsupported
    func prepare(_ language) -> AsyncThrowingStream<Double, Error>            // download progress 0...1
    func start(language) -> AsyncThrowingStream<DictationEvent, Error>        // one session
    func finish() async      // stop capturing, let the recognizer deliver final text
    func cancel() async      // stop now
}
enum DictationEvent { case provisional(String), settled(String), level(Float), interrupted, ended }
```

- `settled` carries a text span that will no longer change, and `provisional` replaces the current unsettled tail. The model keeps `committed + tail`, so a late correction replaces the tail and never duplicates it.
- Errors are a closed enum: `permissionDenied`, `languageUnsupported`, `assetDownloadFailed`, `offline`, `failed`. The model maps each to a notice.

### `SpeechAnalyzer`, not `SFSpeechRecognizer`

The new API is on-device by construction, reports provisional results (`reportingOptions: [.volatileResults]`), handles long dictation, and downloads each language once through `AssetInventory`. `SFSpeechRecognizer` is older, shorter-sessioned, and may send audio to a server. A `DictationTranscriber` fallback is used when `SpeechTranscriber` isn't available for a device or locale. If neither works on the device, `isAvailable` is false and the mic is hidden.

The service converts microphone buffers to `SpeechAnalyzer.bestAvailableAudioFormat`, feeds them as `AnalyzerInput`, computes an RMS level for the meter, and uses `AVAudioSession` in a record mode. Interruptions and route changes are observed there. A route change restarts the session once without telling the person, and if that fails it ends as an interruption.

### One recognizer per session, one language at a time

There is no automatic language detection in `SpeechTranscriber`. Running two recognizers to guess would cost battery and still need a way to pick a winner. So there is one active language, a visible chip to change it, and a remembered choice.

### Live or editable, never both: the commit step

`TextField` can't style part of its text, and letting the person edit text the recognizer is still rewriting would create two writers on one string. So:

- While listening, the composer shows a read-only `DictationTranscript` that matches the field's font, padding and line limit, so nothing jumps. The draft isn't touched until commit.
- **Commit** is the one step every stop path runs: ask the service to `finish()`, wait up to 1 second (an injected `Clock`, so tests don't sleep) for the final text, then write `committed + tail` into the draft at the insertion point.
- Stop paths: the done button, tapping the transcript, send, the language chip, backgrounding, an interruption, a failure, and 60 seconds without speech. All of them call commit, which is what makes "never lost" true by construction and testable once.
- Send calls commit first, then `ChatModel.send()`. `ChatModel` isn't changed.

The insertion point comes from `TextField(text:selection:)` (iOS 18+). The Composer reports the last selection to the model; if the field never had focus, speech goes at the end.

### Text joining is a pure function

`DictationInsertion.join(text:range:insert:locale:)` returns the new text and the new cursor position. It adds a space before the insert unless the previous character is whitespace or an opening bracket or quote, and a space after if the next character is a letter or digit. It adds none for languages written without spaces (`ja`, `zh`, `yue`, `th`, `lo`, `km`, `my`), and never changes the recognizer's capitalization or punctuation. It is in Core so it has plain unit tests with no UI.

### Languages: one remembered list

`UserPreferences.recentDictationLocales` stores BCP-47 identifiers, most recent first, capped at 4 and de-duplicated, changed under the existing `listsLock`. The current language is the first entry, so there is no separate "current language" to get out of step. `DictationModel` reads it through a small `DictationLanguageMemory` protocol so UI tests can fake it.

Default when the list is empty: the active keyboard's language, then `Locale.preferredLanguages` in order, then English (United States), each matched against `supportedLanguages()` (using `SpeechTranscriber.supportedLocale(equivalentTo:)` in the real service). A saved language that isn't supported any more is dropped when the model loads.

The picker (`DictationLanguagePicker`) sorts by the language's name in the app's language, with its region, so variants of one language sit together. A second line shows the language's own name when it differs. Search matches both names and the code. "Recent" repeats the recent languages above the full list, and is hidden while searching.

### Permissions through a broker of its own

Dictation gets its own `SystemPermissionsBroker` over a new `SpeechPermissionAdapter` (`AVAudioApplication` and `SFSpeechRecognizer.requestAuthorization`). The plugins' broker keeps `EventKitPermissionAdapter` alone, so no plugin can ask for the microphone or speech recognition. (An earlier draft routed both through one broker with a composite adapter; the security review asked for the split.) The model asks for both on the first tap and shows the "Open Settings" notice when either is denied. No pre-prompt screen: the system prompt is shown where the intent is clear, and the `Info.plist` strings explain why.

### The composer stays compatible

`Composer` gets an optional `ComposerDictation` value: a state (`unavailable`, `idle`, `preparing(progress)`, `listening(settled, provisional, level)`, `notice`), the language's display name, and the actions (`onMic`, `onDone`, `onLanguage`, `onTapTranscript`, `onCancelDownload`). It holds no speech types, so the design system keeps importing SwiftUI only. When it is `nil` the composer is unchanged, so the existing snapshots keep passing.

Layout: one row when idle. Listening, preparing, and accessibility text sizes use two rows (text on top, controls under it). The mic stays just before send and never swaps places with it, because adding speech to existing text is a core flow. While listening, the mic becomes a done button (a checkmark). While an answer streams the send button is still the stop button for the answer, so the two stops don't get confused.

New components (no new glass; they sit on the composer's one surface):

- `DictationTranscript`: settled text in `.primary`, provisional in `.secondary`, cross-faded with `Motion.quick`, scrolling inside six lines and pinned to the bottom.
- `DictationLevelMeter`: seven brand-tinted capsules updated about 15 times a second, and a still `waveform` symbol with Reduce Motion.
- `LanguageChip`: globe, name, chevron. It falls back to a short code through `ViewThatFits` at large sizes, and its label keeps the full name.
- `ComposerNotice`: icon, message, an optional action, and dismiss.

### VoiceOver must not transcribe itself

With VoiceOver on, the model posts the "Listening" announcement and only starts the service after it finishes (`announcementDidFinish`). Provisional text is never announced, and the transcript's accessibility value is the settled text only. Notices are announced when they appear.

### Alternatives considered

| Option | Why not |
|---|---|
| `SFSpeechRecognizer` | Shorter sessions, possible server use, no managed per-language assets. |
| Let the person edit while listening | Two writers on one string, so corrections would overwrite edits. Commit-then-edit avoids that. |
| Swap mic and send like ChatGPT | The mic has to stay reachable once there is text, because adding more speech is common. |
| Hold-to-talk | Dictated messages are long and get edited. Long-press is used for the language menu. |
| Two recognizers for language detection | Battery cost, and still no good way to pick a winner. |
| Pre-permission explainer screen | Extra step with no new information. The system prompt appears at the moment of use. |

## Risks / Trade-offs

- [The simulator's microphone and speech assets are unreliable] → The service is thin and everything else runs against `FakeDictationService`. A device checklist covers the real service (see tasks).
- [Language support differs by device and iOS version] → Read the list at runtime from the service. Hide the mic when nothing works. Drop saved languages that are no longer supported.
- [Mixed-language speech transcribes poorly] → One visible language chip and a remembered choice. Automatic detection is out of scope.
- [A very long `finish()` wait could delay send] → The wait is capped at 1 second, and provisional text is committed as it stands.
- [`TextField(text:selection:)` selection tracking in a growing multi-line field] → Covered by a UI test that dictates at the middle of a draft. If the selection can't be read on some path, speech goes at the end, which never loses text.
- [Another app or a call takes the audio] → Interruptions end dictation with a commit and a notice. Nothing is lost.
- [Battery and heat in long sessions] → The 60-second no-speech timeout, and capture stops in the background.

## Migration Plan

No data migration. `recentDictationLocales` is a new preference key that is absent until first use. Rollback is removing the mic: pass `nil` for `ComposerDictation`. The composer is then unchanged.

## Open Questions

- Whether to show the download size next to "Download" in the picker depends on what `AssetInventory` reports on the device. The spec only requires the mark, so this can be answered during implementation.
