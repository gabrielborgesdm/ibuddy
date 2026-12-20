# Roadmap

Capabilities are added a little at a time. Each milestone:
- is a **small set of OpenSpec changes** (usually 1 to 4), each of which can be merged on its own;
- ships as a **TestFlight build** (once the first one is set up, see [Later](#later));
- ends with a **demo phrase** that works in the app **and** from the Action Button or Siri;
- adds an **eval scenario** for that phrase;
- is **tried on a device, then locked in with a test per spec scenario**, and meets the **Definition of Done** ([CONTRIBUTING.md](../CONTRIBUTING.md)).

OpenSpec proposals are written **only for the next milestone**, so they reflect what the previous one taught us.

| Milestone | OpenSpec changes | Demo phrase / what it unlocks | North star | Depends on | Status |
|---|---|---|---|---|---|
| **M0: Foundation** | `add-project-foundation` | On-device chat, Reminders plugin, confirmations, Action Button/Siri, design system, project and attachment data model. *"Remind me to buy milk"* | n/a | n/a | ✅ (code complete; TestFlight moved to [Later](#later)) |
| **Dictation** | `add-chat-dictation` | Speak a message into the chat composer, on the device, in any language it supports, then edit and send it. Lands before M1 | n/a | M0 | ✅ (archived 2026-12-17; main spec `dictation`) |
| **M1: Cloud models** | `add-chatgpt-sign-in` (use your ChatGPT plan, no keys; stops instead of switching providers), `add-chatgpt-web-search` | The same requests through your ChatGPT plan, with web search in its answers | supports all | M0 | ✅ (`add-chatgpt-sign-in` archived 2026-12-18, main spec `chatgpt-sign-in`; `add-chatgpt-web-search` archived 2026-12-19). `add-openai-compatible-provider` and `add-anthropic-provider` (BYOK keys) were withdrawn 2026-12-18: the plan covers ChatGPT, and Claude subscriptions can't be used by third-party apps. Ollama and LM Studio would come back through an OpenAI-compatible provider if wanted |
| **M2: Calendar + memory** | `add-calendar-plugin`, `extend-user-memory` | *"Add dentist Friday 3pm to my calendar and remind me the day before"*; *"remember I live in Lisbon"* | #2 (part) | M0 | `add-calendar-plugin` built through 1.15 (1.6 and 1.16–1.20 open), Try it (2.1) not done; `extend-user-memory` not started |
| **M3: Auto routing** | `add-model-routing-auto` (+ fallback, better context budget) | Simple or private requests stay on-device; complex ones go to the cloud; works offline. Auto must respect the routing mode: only "Preferred, then on-device, then others" may switch providers on its own, the rest stop and offer | supports all | M1 | |
| **M4: Images + files in chat** | `rework-chat-experience` (attachments, the model picker and the new chat layout), `add-share-extension`, `extend-ask-intent-file-input` | *"What's in this screenshot?"*, *"summarize this PDF"*, Share → IBuddy, "Ask about this screenshot" from the Action Button | #5 (part) | M1 | `rework-chat-experience` merged (PR #3, #5) and archived 2026-12-19; `add-share-extension` and `extend-ask-intent-file-input` not started |
| **M5: Knowledge plugin (general RAG)** | `add-file-access`, `add-knowledge-plugin`, `add-files-and-folder-sources`, `extend-ingestor-large-files` | *"Compare these 3 PDFs"*; add a folder: *"what do my documents say about my lease renewal?"* | **#5** done | M0 (M4 for the composer) | |
| **M6: Projects** | `add-projects`, `extend-knowledge-project-scope`, `add-project-entity` | *"In my Japan Trip project, what's still left to book?"* | **#6** done | M5 | |
| **M7: Obsidian, read** | `add-obsidian-plugin` (pick the vault, `list/search/read_note`) | *"Look in my Obsidian notes, when am I traveling back?"* (text search) | #1 (part) | M0 + `add-file-access` | |
| **M8: Obsidian, RAG + write** | `extend-obsidian-knowledge-and-write` | Search by meaning across the vault; *"add 'book hotel' to my Lisbon trip note"*; the vault in a project | **#1** done | M5, M7 (M6) | |
| **M9: Web + music** | `add-capability-backends`, `add-web-search-capability`, `add-music-capability` (MusicKit) | *"Play that famous song from GTA VI"*, even from Siri | **#3** done | M1, M3 | |
| **M10: Location + places** | `add-location-context`, `add-places-capability` (MapKit, then Google Places) | *"Top-rated restaurants near me"*, with a map card | **#4** done | M1, M9 | |
| **M11: Email** | `add-accounts`, `add-mail-imap`, `add-mail-send` | *"Anything from the airline in my email?"* → *"reply that I'll be late"* | **#2** done | M1, M2 (M5) | |
| **M12: Remote plugins** | `add-mcp-remote-plugins` (+ OAuth) | Connect any MCP server without an app release | extends all | M11 | |
| **M13: Polish + reach** | `add-voice-quick-ask` (reuses `DictationService` from `add-chat-dictation`), `add-spotify-backend`, `add-shortcuts-bridge`, `add-proxy-provider`, `polish-onboarding-and-brand`, App Store readiness | Voice-first Quick Ask, Spotify, Shortcuts as tools, no-key mode through the proxy, App Store submission | extends all | the milestones before it | |

## Why this order

- The Knowledge plugin (M5) is built as a **general** plugin **before** Obsidian or Projects use it, so its API isn't shaped around one source.
- If you want Obsidian sooner, M7 only needs M0 plus the small `add-file-access` change, so it can run alongside M1 to M6.
- M4 comes before M5 because attachments are the main way files get in. M5 then switches large files from inline to indexed.
- M9 needs cloud models (M1) for fresh world knowledge, and it introduces the capability-backend mechanism that M10 reuses. ChatGPT turns already search the web with OpenAI's own search (`add-chatgpt-web-search`), so `add-web-search-capability` is for the other providers, the on-device model first.
- Email (M11) comes late because it's the riskiest for security. It should land once confirmations and routing have matured.

## Later

- **First TestFlight build** (moved out of M0, task 11.4). Archive the Release build and upload it through TestFlight internal testing ([ADR 0011](decisions/0011-distribution-xcode-testflight-first.md)). Then check that it installs from TestFlight, run the M0 device checklist again on that build, and check that Xcode's privacy report for the archive has no warnings. Until then, builds are installed from Xcode.
