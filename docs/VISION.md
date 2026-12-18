# Vision

## The problem

Phone assistants make you choose. You can use a private on-device model that doesn't know much, or a powerful cloud model that can't reach your phone, your notes or your apps. Switching between providers means switching apps, and none of them are one tap away from the Action Button.

## What IBuddy is

IBuddy is one assistant that:
- **routes each request to the right model**: Apple's on-device model, OpenAI, Anthropic, or any OpenAI-compatible endpoint;
- **acts through plugins**: Reminders, Calendar, Obsidian, Music, Places, Mail, MCP servers, and plugins you write yourself;
- **knows your stuff** through a general Knowledge (RAG) engine over your notes, files and folders, organized into **projects**;
- **is one tap away**: Action Button, Control Center, Siri, Shortcuts and the Share Sheet all run the same agent.

## Principles

1. **Private by default, local first.** Simple and private requests stay on-device. Every plugin, project and knowledge source can be marked "never send to the cloud", and the router obeys.
2. **You hold the keys.** Bring your own API keys, stored in the Keychain. No telemetry.
3. **Nothing happens behind your back.** Writes, sends and deletes ask for confirmation. Content from email, the web or shared notes is treated as untrusted and can never trigger actions without your approval.
4. **Quick to invoke.** Every capability works from a quick action, not only inside the app.
5. **Provider-agnostic and extensible.** Models, plugins, capability backends (Apple Music or Spotify, MapKit or Google Places) and knowledge sources are all swappable extension points.
6. **Native and accessible.** It follows Apple's Human Interface Guidelines and Liquid Glass, supports Dynamic Type, VoiceOver and dark mode, and uses no web views.
7. **Open and spec-driven.** It's MIT licensed. Every behavior is specified in OpenSpec and covered by a test for each scenario.

## North-star scenarios

These six requests shaped the architecture. The [roadmap](ROADMAP.md) completes them one milestone at a time.

| # | Request | What it exercises |
|---|---|---|
| 1 | "Look in my Obsidian notes and tell me when I'm traveling back." | A user-authored plugin, vault file access, explore, search, read and update tools, RAG, and date context |
| 2 | "Add to my calendar, add to my reminders, see my email." | Several connectors in one request (EventKit, IMAP), confirmations, untrusted input |
| 3 | "Play that famous song from GTA VI." | Fresh world knowledge (cloud or web search), a music capability with a backend you choose, audio started from an intent |
| 4 | "Top-rated restaurants near me." | Location (also from Siri), a places capability with a backend you choose, rich result cards |
| 5 | "What's in this screenshot?" / "Compare these 3 PDFs." | Image and file attachments, vision routing, OCR fallback, large files indexed |
| 6 | "In my Japan Trip project, what's still left to book?" | Projects with instructions and knowledge (files, folders, the vault), and RAG scoped to the project |

## Capability map

| Area | Capabilities |
|---|---|
| Models | `providers`, `model-routing`, `context-budget` |
| Agent | `agent`, `tool-routing`, `confirmations`, `security` |
| Extensibility | `plugin-sdk`, `plugin-composition`, `capabilities`, `remote-plugins` |
| Knowledge | `knowledge`, `file-access`, `attachments`, `projects` |
| Experience | `chat`, `quick-actions`, `design-system`, `user-memory` |
| Connectors | `reminders`, `calendar`, `obsidian`, `music`, `web-search`, `places`, `location`, `mail`, `accounts` |

## Scope

**v0.1 (foundation, M0):**
- on-device chat;
- the Reminders plugin;
- confirmations;
- quick actions (Action Button, Siri, Shortcuts);
- the plugin SDK, plugin composition and the design system;
- the project and attachment data model.

**After v0.1:** see [ROADMAP.md](ROADMAP.md).

**Out of scope (for now):**
- Android and macOS apps;
- a hosted backend. A self-hostable proxy comes later, as just another provider;
- downloading plugin code at runtime, which App Store rule 2.5.2 forbids;
- background "agents" that act without being invoked;
- reading the Mail app's data, for which iOS has no API.
