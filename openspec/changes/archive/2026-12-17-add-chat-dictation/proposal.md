# Proposal: add-chat-dictation

## Why

Typing is the only way to talk to IBuddy in the chat. People expect to be able to speak: tap a mic, watch the words appear in the message box as they talk, fix a word or two, and send. The Claude app works this way, and it is the natural counterpart to the voice-first Quick Ask planned for M13.

iOS 26, our deployment target, ships `SpeechAnalyzer` and `SpeechTranscriber`. They transcribe **on the device**, show provisional text while the person is still speaking, and correct it a moment later. That fits IBuddy's private, on-device approach, and it means dictated audio never leaves the phone.

**Roadmap.** This is a small follow-up to M0, done before M1. It doesn't complete any north-star scenario. It improves the chat that all of them use, and it creates the dictation service that M13 (`add-voice-quick-ask`) will reuse instead of building its own.

## What Changes

- **A mic button in the composer**, next to send. Tapping it starts on-device dictation. The words appear in the message box while the person talks: the provisional tail is dimmed, and it turns into normal text as it is corrected.
- **Editing.** Text is either live or editable, never both. Stopping (the done button, tapping the text, sending, switching language, going to the background, or an interruption) always commits what was heard as ordinary text. Nothing that was transcribed is lost. Dictating again adds speech at the cursor.
- **Any language the device supports**, one at a time. A language button shows while listening, and a long-press on the mic opens a quick menu. The picker is a searchable sheet: the languages the person used recently sit on top, the rest are one list sorted by name, and ones that need a one-time download are marked. The choice is remembered across launches.
- **Language downloads.** A language that isn't installed yet is downloaded the first time, with progress, and dictation starts by itself when it is done. Offline and failed downloads show a clear notice.
- **Permissions and errors.** The first tap asks for microphone and speech access with the system prompts. A denied permission shows a notice with a route to Settings. Calls, Siri and failures stop dictation and keep the text. The mic is hidden on a device that can't transcribe on-device.
- **Accessibility.** VoiceOver announces "Listening" and capture starts only after the announcement ends, so the mic never transcribes VoiceOver. Provisional updates are not announced. The layout works at the largest text sizes, and Reduce Motion and Reduce Transparency are respected.
- **No new dependencies.** It uses the Speech and AVFoundation frameworks that come with iOS, so no ADR is needed.

## Capabilities

### New Capabilities

- `dictation`: speaking a message into the chat composer. This covers starting and stopping, live and committed text, editing and inserting at the cursor, language choice and memory, language downloads, permissions, interruptions and errors, and accessibility.

### Modified Capabilities

None. The `chat` and `design-system` capabilities are still part of the unarchived `add-project-foundation` change, so there is no main spec to change yet. The composer behavior is specified in `dictation`, and it extends the Composer component that `design-system` already describes. If `add-project-foundation` is archived first, the composer requirements can be moved into `design-system` when this change is archived.

## Impact

- **`IBuddyCore`:** a `DictationService` protocol, its value types, and the pure text-joining function.
- **`IBuddyServices`:** a `SpeechAnalyzer`-based service, microphone and speech permissions (through the existing `SystemPermissionsBroker`), and the remembered languages in `UserPreferences`.
- **`IBuddyDesignSystem`:** the Composer gains the mic, live transcript, level meter, language chip and notice. Without dictation it looks exactly as it does today.
- **`IBuddyUI`:** a `DictationModel`, the language picker, and the wiring in `ChatView`.
- **`IBuddyTestSupport`:** a fake dictation service.
- **`App`:** `AppEnvironment` wiring, and the `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` keys in `Info.plist`. The privacy manifest gains one required-reason declaration, `NSPrivacyAccessedAPICategoryActiveKeyboards` with reason `54BD.1`, because the default language is read from the active keyboard and never leaves the device. Audio is neither stored nor sent anywhere, so nothing else changes.
- **Docs:** `docs/DESIGN.md`, `docs/ARCHITECTURE.md` and `docs/ROADMAP.md`.

## Out of scope

- Reading answers aloud (text-to-speech). It arrives with voice Quick Ask in M13.
- Voice Quick Ask from Siri or the Action Button (M13).
- Automatic language detection, or mixing two languages in one sentence. One language is active per dictation.
- Hold-to-talk, and recording or storing audio.
- Dictating in the Quick Ask surface, in Settings, or anywhere other than the chat composer.
- Sending audio to a cloud speech service.
