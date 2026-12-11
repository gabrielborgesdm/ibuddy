# Proposal: add-project-foundation

## Why

IBuddy has its standards, docs and tooling, but no product yet. Every later milestone (cloud providers, Obsidian, Knowledge, music, places, email, MCP) plugs into the same seams: provider → agent → plugin → tool → confirmation → result card, invoked from the app or from a quick action. Those seams need to be **real and proven end to end** before anything is built on them. Changing the SDK or the data model after plugins exist would be a breaking change.

This is **milestone M0** in [docs/ROADMAP.md](../../../docs/ROADMAP.md). It does not complete any north-star scenario by itself. It builds the parts that all six depend on, and it delivers the first demo phrase: *"Remind me to buy milk"*, which works from the app, from Siri and from the Action Button.

## What Changes

- **Model providers.** A provider contract with streaming, tool calls, capability flags and availability. There are two providers: Apple's on-device model, and a scripted mock for tests, previews and CI.
- **Agent loop.** One orchestrator for every surface. It assembles context, picks tools, picks a model (the user's default plus fallback; `auto` comes in M3), keeps history within a context budget, calls tools, asks for confirmation, and returns result cards. It enforces a step limit, cancellation and a deadline, runs one turn at a time per conversation, and records every turn in its conversation, whichever surface started it.
- **Plugin SDK.** Plugin manifest, tools with declared effect and trust, result cards, context providers and settings. Plugins can also **provide services to other plugins** through a dependency graph that degrades gracefully. Capability, Knowledge and attachment protocols are **defined now, built later**, so later milestones don't need breaking SDK changes.
- **Confirmations and security.** Side-effecting tools always ask first. Untrusted content can't trigger sends or deletes silently, including when it sits in earlier history. Data marked `cloudAllowed = false` never leaves the device, and every saved message records the policy and trust of the content it came from. Rendered answers never load remote content on their own.
- **Reference plugin: Reminders** (EventKit). It lists reminders (read) and adds one (write, with confirmation), handles permissions, and renders a result card.
- **Quick actions.** An Ask intent that answers without opening the app, an Open Quick Ask intent, a Control Center / Action Button control, and Siri phrases. All of them run the same agent and respect a time budget with handoff to the app. Permissions are requested in place from Siri, with a fallback to the app.
- **Chat.** Streaming chat and Quick Ask, with conversations persisted in a **"General" project**. The project and attachment data model is **final from day one**, so M4 and M6 need no migration.
- **User memory**, minimal for now: profile fields (name, home city) used as context.
- **Design system and UI.** Tokens, the first components, markdown rendering of streamed output, Liquid Glass in the composer, and Settings (providers, plugins, preferences, memory). Everything meets the UI quality bar.
- **Test infrastructure.** Contract suites (`LLMProviderContract`, `PluginContract`), fakes, snapshot tests, and an eval runner with Reminders scenarios.
- **The Xcode project itself.** App and Widgets targets, App Group, Keychain sharing, entitlements and a privacy manifest.

## Capabilities

### New Capabilities

- `providers`: the contract every model provider fulfils (streaming, tool calls, capabilities, availability, errors), and the on-device provider.
- `agent`: the agent loop shared by every surface (steps, tool calls, step limit, cancellation, deadline, recording turns, one turn per conversation).
- `model-routing`: choosing the provider for a turn (user default, fallback, data-policy enforcement).
- `context-budget`: fitting history and tool output into the chosen model's context window.
- `tool-routing`: choosing which plugins' tools are offered to the model for a request.
- `confirmations`: user consent before side-effecting tools run, in the app and in intents.
- `security`: untrusted output handling, data policy (`cloudAllowed`), secret handling, and no remote loading when answers render.
- `plugin-sdk`: what a plugin declares and provides (manifest, tools, cards, context, settings, permissions).
- `plugin-composition`: plugins that provide and require services, dependency validation, degrading gracefully.
- `reminders`: the Reminders plugin (list and add reminders).
- `quick-actions`: Ask and Open Quick Ask intents, the control, Siri phrases, permissions from Siri, time budget and handoff.
- `chat`: conversations, streaming, stop, history, the "General" project.
- `user-memory`: profile facts the user keeps and the agent uses as context.
- `design-system`: shared tokens and components, markdown rendering, and the accessibility quality bar.

### Modified Capabilities

None. This is the first change.

## Impact

- **Code:**
  - every `IBuddyKit` module;
  - a new `Packages/IBuddyPlugins` package (Reminders);
  - new `App/` and `Widgets/` targets in a new `IBuddy.xcodeproj`;
  - `Evals/` runner.
- **Dependencies:** **MarkdownUI** (`gonzalezreal/swift-markdown-ui`) in DesignSystem, and **swift-snapshot-testing** (tests only). Both are approved in [ADR 0006](../../../docs/decisions/0006-dependency-policy.md).
- **Entitlements / Info.plist:**
  - App Group and Keychain access group;
  - the Reminders full-access usage string;
  - the privacy manifest (`PrivacyInfo.xcprivacy`).
- **Signing:** builds need a paid developer team in `Config/Local.xcconfig` for device installs. Simulator builds and CI need no signing.
- **Public API:** the first release of `IBuddyPluginSDK` is **0.1.0**. Pre-1.0 minor versions may still break, and each break is recorded in the change's `design.md`.

## Out of scope

- Cloud providers, API keys and the provider picker's cloud entries (M1).
- A per-source setting for restricted data with cloud models ("Never", "Ask me each time", "Allow") (M1). M0 records which source restricted each message, and treats restricted content as on-device only.
- `IBuddyPlugin.backgroundWork()` (M5, with Knowledge indexing). It is added later as a non-breaking method with a default implementation.
- Translations beyond English. All user-facing strings go through String Catalogs from the start.
- `auto` model routing (M3). In M0 only the user's default, on-device-only, and fallback are implemented.
- Attachments, the Share Extension and `AttachmentIngestor` behavior (M4). Only the **data model** and `InputAttachment` type are included.
- Knowledge/RAG, file access and folder sources (M5). Only the **protocols** are included.
- Project UI, project instructions and `ProjectEntity` (M6). Only the **data model** and the seeded "General" project are included.
- Capability backends and their tools (music, places, mail, web search) (M9 to M11). Only the **protocol skeletons** are included.
- Calendar, Obsidian, MCP, accounts and OAuth (later milestones).
- Location context and `CLServiceSession`. There is an on-device **spike** only (see tasks), with no spec.
- App Store submission, an app icon and onboarding polish (M13).
