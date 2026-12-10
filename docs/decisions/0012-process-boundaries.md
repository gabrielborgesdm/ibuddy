# 0012: Process and data boundaries

- Status: Accepted
- Date: 2026-12-09

## Context
Intents, widgets and share extensions run with tight memory and time limits, and they need shared data. These boundaries are painful to change later.

## Decision
- **App Group** for the SwiftData store, attachment copies and plugin storage. **Keychain access group** for secrets.
- `AskIBuddyIntent` lives **only in the app target**, so it runs in the app's process. Extensions never run models. `OpenQuickAskIntent` is shared with Widgets for the Control Center / Action Button control.
- Intent runs have a soft deadline, then hand off to the app (or to a local notification).
- Audio is started through `AudioPlaybackIntent`. Location from Siri uses `CLServiceSession`.
- The Share Extension only copies items into the App Group inbox.

## Consequences
Every surface uses the same agent code path. Extensions stay small. The location path from Siri must be spiked early on a device.
