---
name: new-capability-backend
description: Add a backend to an IBuddy capability (e.g. Spotify for music, Google Places for places) that users can select in Settings. Use when adding an alternative implementation of MusicService, PlacesService, CalendarService, MailService or WebSearchService.
---

# New capability backend

The model only sees the capability's tools (`music_play`, `places_search`, …), which are defined in the SDK. A backend is a plugin that `provides` the capability and implements its protocol.

1. **OpenSpec change first** (`add-<backend>-backend`). Its scenarios cover: selecting it in Settings sends calls to this backend; it's unavailable without credentials; and what happens when the provider doesn't support a feature (for example, Places without ratings).
2. Create the plugin with the `new-plugin` skill. Its manifest has `provides: [.<capability>]`, and it implements `<Capability>Service`.
3. **Don't add new model-facing tools** for things the capability already covers. If the capability protocol is missing something, extend it in the SDK, which needs a semver bump and a note in the change's `design.md`.
4. Tests: `CapabilityBackendContract.verify(backend, capability: .<capability>)` plus tagged scenario tests, using fixtures or fakes only.
5. Run the checks listed in the `new-plugin` skill.
