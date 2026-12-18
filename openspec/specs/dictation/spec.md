# dictation Specification

## Purpose

Speaking a message into the chat composer. The words appear while the person talks, in any language the device supports, and they can be edited before sending. Everything runs on the device.

## Requirements

### Requirement: The composer offers dictation
When the device can transcribe speech on-device, the composer SHALL show a mic button next to the send control. When it can't, the composer SHALL show no mic button and look and behave as it does without dictation.

#### Scenario: Mic is shown next to send
- **WHEN** on-device transcription is available and the composer is empty
- **THEN** the composer shows a mic button labelled "Dictate" just before a disabled send button

#### Scenario: Mic hidden on unsupported device
- **WHEN** the device can't transcribe speech on-device
- **THEN** the composer shows no mic button

### Requirement: Words appear while the person speaks
While listening, the composer SHALL show what has been heard so far. Text that may still be corrected SHALL look different from text that is settled, and SHALL be replaced as the correction arrives.

#### Scenario: Live text while speaking
- **WHEN** the user taps the mic and the first words are heard as provisional text "call Ana", then settle as "Call Ana."
- **THEN** the composer first shows "call Ana" in the dimmed style, then "Call Ana." in the normal style
- **AND** the keyboard is hidden while listening

#### Scenario: Nothing heard yet
- **WHEN** the user taps the mic and has not spoken
- **THEN** the composer shows "Listening…" in place of its placeholder

### Requirement: Dictated text is never lost
Text is either live or editable, never both. Every way listening can end SHALL commit what was heard into the draft as ordinary editable text. Provisional text SHALL be kept as it stands if its correction doesn't arrive within one second.

#### Scenario: Tapping the text ends listening
- **WHEN** listening with settled text "Hello" and provisional text "wor", and the user taps the text
- **THEN** listening stops and the draft is "Hello wor", or the corrected text if it arrives within one second
- **AND** the field is focused, editable, and has the cursor at the end

#### Scenario: Interruption keeps the text
- **WHEN** a phone call interrupts listening with settled text "Pick up milk" and provisional text "and eg"
- **THEN** the draft becomes "Pick up milk and eg" and is editable
- **AND** the composer shows "Dictation stopped."

#### Scenario: Going to the background keeps the text
- **WHEN** the app goes to the background while listening with the text "Remind me at nine"
- **THEN** listening stops and the draft is "Remind me at nine", with no notice

#### Scenario: Recognizer failure keeps the text
- **WHEN** speech recognition fails while listening with the text "Buy bread"
- **THEN** the draft is "Buy bread" and the composer shows "Dictation stopped unexpectedly. Your text is kept."

#### Scenario: Long silence ends listening
- **WHEN** nothing has been said for 60 seconds while listening
- **THEN** listening stops and what was heard is committed

#### Scenario: Pauses do not end listening
- **WHEN** the user pauses for several seconds while listening
- **THEN** listening continues

### Requirement: Dictation adds to the draft at the cursor
Starting dictation SHALL insert the new speech where the cursor was in the draft, replacing any selected text, or at the end if the field was never focused. The insert SHALL be joined to the surrounding text with a single space where the language uses spaces, and the recognized capitalization and punctuation SHALL be kept.

#### Scenario: Dictation inserts at the cursor with a joining space
- **WHEN** the draft is "Book a table" with the cursor at the end, and the user dictates "for two"
- **THEN** the draft becomes "Book a table for two"

#### Scenario: Dictation replaces a selection
- **WHEN** the draft is "Meet at noon" with "noon" selected, and the user dictates "three"
- **THEN** the draft becomes "Meet at three"

#### Scenario: No joining space for Japanese
- **WHEN** the language is Japanese, the draft is "明日", and the user dictates "会議"
- **THEN** the draft becomes "明日会議"

### Requirement: Sending while listening sends everything that was said
Tapping send while listening SHALL finish dictation, commit the text, and send the whole draft as one message.

#### Scenario: Send while listening sends everything
- **WHEN** listening with the text "Call Ana" and the user taps send
- **THEN** dictation stops, "Call Ana" is committed, and "Call Ana" is sent as one message

### Requirement: Dictation and answers are independent
Dictation SHALL be available while an answer is streaming. The stop control for the answer SHALL stop only the answer, and the control that finishes dictation SHALL stop only dictation.

#### Scenario: Dictating while an answer streams
- **WHEN** an answer is streaming and the user taps the mic
- **THEN** listening starts and the answer keeps streaming

#### Scenario: Stopping the answer keeps listening
- **WHEN** listening while an answer streams, and the user taps the stop control for the answer
- **THEN** the answer stops and listening continues

### Requirement: Any supported language can be chosen and is remembered
The person SHALL be able to dictate in any language the device supports, one at a time. Their choices SHALL be remembered across launches, the last four SHALL be offered first, and the most recent one SHALL be used for the next dictation. A saved language that is no longer supported SHALL be dropped without an error.

#### Scenario: Recent languages are remembered
- **WHEN** the user picks Portuguese (Brazil), dictates, and relaunches the app
- **THEN** Portuguese (Brazil) is the language for the next dictation and is first under "Recent"

#### Scenario: Recent languages keep the last four
- **WHEN** the user has used five different languages
- **THEN** "Recent" lists the four most recent, most recent first

#### Scenario: Language no longer supported
- **WHEN** the saved language is no longer supported by the device
- **THEN** dictation uses the next recent language that the device still supports, or the default language when there is none, and the saved one is no longer listed under "Recent"

### Requirement: A language is chosen by default
When no language has been chosen, dictation SHALL use the first of these that the device supports: the active keyboard's language, the user's preferred languages in order, then English (United States).

#### Scenario: Default language follows the keyboard
- **WHEN** no language has been chosen and the keyboard language is Spanish (Mexico), which is supported
- **THEN** dictation uses Spanish (Mexico)

#### Scenario: Default language falls back to preferred languages
- **WHEN** no language has been chosen, the keyboard language isn't supported, and the first preferred language is Portuguese (Brazil), which is supported
- **THEN** dictation uses Portuguese (Brazil)

### Requirement: The language is easy to see and change
While listening, the composer SHALL show the current language and let the person change it. A long-press on the mic SHALL offer the recent languages and the full list. The full list SHALL be searchable by name, by the language's own name, and by code, and SHALL mark languages that need a download.

#### Scenario: Changing language while listening
- **WHEN** listening in English (UK) and the user taps the language button and picks Portuguese (Brazil)
- **THEN** the text heard so far is committed and dictation continues in Portuguese (Brazil)

#### Scenario: Quick menu on long-press
- **WHEN** the user long-presses the mic
- **THEN** a menu shows up to four recent languages, with the current one checked, and "More Languages…"

#### Scenario: Search the language list
- **WHEN** the user types "pt-BR" or "Portuguese" or "Português" in the language list
- **THEN** one flat list shows Portuguese (Brazil), and "Recent" is hidden

#### Scenario: Languages needing a download are marked
- **WHEN** the language list is shown and Arabic (Saudi Arabia) is not installed
- **THEN** it is marked "Download", and installed languages carry no mark

### Requirement: Languages that aren't installed are downloaded once
Choosing a language whose speech data isn't on the device SHALL download it, with progress, and SHALL start listening when the download finishes if the composer is still waiting for it. The person SHALL be able to cancel the wait.

#### Scenario: Language needs a download
- **WHEN** the user picks a language that isn't installed and the device is online
- **THEN** the composer shows "Downloading … %" with a cancel control
- **AND** listening starts automatically when the download finishes

#### Scenario: Cancel the download wait
- **WHEN** the composer shows the download progress and the user taps cancel
- **THEN** the composer returns to its idle state and doesn't start listening when the download finishes

#### Scenario: Offline download
- **WHEN** the chosen language isn't installed and the device is offline
- **THEN** the composer shows a notice that a one-time download needs an internet connection, and the draft is unchanged

#### Scenario: Download fails
- **WHEN** the download of a language fails
- **THEN** the composer shows a notice with "Try Again", and the draft is unchanged

### Requirement: Permissions are requested when they are needed
The first tap on the mic SHALL ask for microphone and speech recognition access with the system prompts, with no extra screen before them. If either is denied, the composer SHALL say so and offer a way to Settings.

#### Scenario: First tap asks for permission
- **WHEN** the user taps the mic for the first time
- **THEN** the system asks for microphone and speech recognition access, and listening starts once both are granted

#### Scenario: Microphone denied
- **WHEN** microphone access is denied and the user taps the mic
- **THEN** the composer shows "Microphone access is off." with an "Open Settings" button, on every later tap too

### Requirement: Dictation stays on the device
Audio SHALL NOT leave the device, and SHALL NOT be saved. A dictated message SHALL be treated like any typed draft: it goes to a model only when the user sends it.

#### Scenario: Nothing is sent or saved while dictating
- **WHEN** the user dictates a message and doesn't send it
- **THEN** no request is made to any model or server, and no audio is stored

#### Scenario: Sent dictation follows the same routing as typed text
- **WHEN** the user sends a dictated message
- **THEN** it is routed and saved exactly as the same text typed by hand

### Requirement: Dictation gives feedback while it listens
While listening, the composer SHALL show that the microphone is hearing the person, and SHALL give a haptic when listening starts and stops. With Reduce Motion on, the level display SHALL be still.

#### Scenario: Level meter follows the voice
- **WHEN** listening and the audio level changes
- **THEN** the level meter follows it

#### Scenario: Reduce Motion makes the meter still
- **WHEN** listening with Reduce Motion on
- **THEN** the level meter is a still waveform symbol and the dimmed text changes to normal without animation

### Requirement: Dictation is accessible
With VoiceOver on, starting dictation SHALL announce "Listening" and SHALL start capturing only after the announcement ends, so the microphone doesn't transcribe VoiceOver. Provisional updates SHALL NOT be announced. The controls SHALL have clear labels, and the composer SHALL work at the largest text sizes without clipping.

#### Scenario: VoiceOver doesn't hear itself
- **WHEN** VoiceOver is on and the user starts dictation
- **THEN** "Listening" is announced, capture starts only after the announcement ends, and provisional updates are not announced

#### Scenario: Controls are labelled
- **WHEN** VoiceOver reads the composer in each state
- **THEN** the mic reads "Dictate", the done control reads "Stop Dictation", the cancel control reads "Cancel Download", and the language button reads "Dictation language, English (United Kingdom)"

#### Scenario: Largest text size and Reduce Motion
- **WHEN** listening at the largest accessibility text size
- **THEN** the composer uses two rows with the language button and both controls fully visible and nothing clipped, in light and dark appearance
