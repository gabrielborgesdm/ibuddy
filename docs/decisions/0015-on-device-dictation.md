# 0015: Dictation runs on the device and never goes through the agent

- Status: Accepted
- Date: 2026-12-17
- Change: `add-chat-dictation`

## Context
People want to speak a message instead of typing it. The keyboard's own dictation already exists, but it hides the composer behind the keyboard and can't be tied to the app's language memory, its VoiceOver flow or its composer layout. iOS 26 added `SpeechAnalyzer`, which transcribes on the device once a language's assets are installed. Speech is private: what someone says before they choose to send it should not leave the phone, be stored, or reach a model.

## Decision
- **On-device only.** `SpeechAnalyzerDictationService` uses `SpeechAnalyzer` with `SpeechTranscriber`, or `DictationTranscriber` for a language the first doesn't handle. A language without installed assets is downloaded first, with progress shown. Server recognition is never used.
- **Speech becomes draft text, nothing more.** Dictation does not go through the agent, the model router or the conversation store. It writes into the draft, and the draft is sent like typed text, with the same routing and `cloudAllowed` rules.
- **Audio and text stay in memory.** The microphone tap converts buffers in memory and hands them to the analyzer. `scripts/check-architecture.swift` fails if the dictation code uses file writing, recording or networking APIs.
- **A permission broker of its own.** Dictation asks for the microphone and speech recognition through its own `SystemPermissionsBroker` over `SpeechPermissionAdapter`. The plugins' broker never gets that adapter, so no plugin can ask for the microphone.
- **One commit step.** Every way listening ends (Done, tapping the words, send, a language change, the background, silence, an interruption, a failure, leaving the chat) goes through one step that waits up to one second for the recognizer's last correction and then writes the words at the cursor. Nothing that was heard is lost.
- **Leaving stops it.** When the chat goes away, `DictationModel.stop()` ends capture, keeps the words in the draft, stops a download, and makes a start that is still waiting give up. The session also re-checks after every wait that it is still wanted before it takes the audio session or the microphone.
- **A port for the rest of the app.** `DictationService` lives in Core so the UI is tested with `FakeDictationService`, UI tests use `ScriptedDictationService` (`--mock-dictation`), and M13's voice Quick Ask can reuse it.

## Consequences
- Dictation works offline once a language is installed, and costs nothing per use.
- Supported languages are whatever the device's `SpeechTranscriber` and `DictationTranscriber` offer. The language list is read from the device.
- The real service has no seam for recorded audio yet. The recognizer is checked by an integration test over a recorded clip when English (United States) is installed, and the session's start and stop logic is reviewed rather than unit-tested. A file-input seam is a follow-up.
- The first use of a new language needs a download, and the person waits for it.
