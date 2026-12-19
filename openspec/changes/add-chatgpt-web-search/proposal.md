# Proposal: add-chatgpt-web-search

## Why

With ChatGPT, IBuddy can only answer from what the model already knows, so "what's the latest iOS version?" or "who won last night's game?" get stale or made-up answers. OpenAI's Sign in with ChatGPT docs (Preview limitations, read 2026-12-18) list the hosted **web search** tool as supported on plan usage, "subject to model and account/workspace policy". So ChatGPT can search the web with no key, no second bill and no new service. The `add-chatgpt-sign-in` design said hosted tools aren't supported. That is true of image generation, file search, Code Interpreter and hosted MCP, but not of web search.

Milestone: this brings forward part of **M9: Web + music** for ChatGPT turns. North star **#3** ("Play that famous song from GTA VI") needs fresh world knowledge, and this change supplies it when ChatGPT answers. The music half and search for the on-device model stay in M9.

## What Changes

- **A spike first.** With a real plan token, send a Responses request that offers `{"type": "web_search"}` next to function tools, and record what comes back as fixtures: whether it's accepted, the stream's web-search events, where citations appear (annotations and inline links in the text), what a Free account gets, and the error when an account or model doesn't allow search. The result goes into ADR 0016 as an addendum. If plan usage refuses web search, the change stops there.
- **Every ChatGPT request offers web search.** The model decides whether to search (`tool_choice` stays automatic). IBuddy doesn't force a search, and there's no setting: search is always on for ChatGPT. Asking it to search usually makes it search, but that's the model's call.
- **A new capability flag.** `ProviderCapabilities` gains `supportsWebSearch`, the `nativeWebSearch` flag that `docs/ARCHITECTURE.md` already describes but the code never had. ChatGPT declares it. The on-device provider doesn't. The agent asks for web search only from a provider that declares it.
- **New stream events.** `ChatEvent` gains a web-search event (started and finished, with the query when OpenAI gives it) and a citation event (URL and title). The ChatGPT stream parser emits them in stream order. **BREAKING** for code that switches over `ChatEvent` exhaustively (pre-1.0, minor-version bump).
- **The chat shows the search.** While ChatGPT searches, the conversation shows "Searching the web…" in place of the thinking indicator, like a running tool.
- **Answers show their sources.** An answer that cited web pages keeps its inline links, and its action row and long-press menu get **Sources**, which lists each cited page once (title, and the site taken from the address). Tapping one opens it in the default browser. The sources are saved with the message, so they survive relaunch.
- **Inline citations become source chips.** The `([apple.com](…))` links ChatGPT writes after a cited sentence show as small chips naming the site, using the `CitationChip` that `docs/DESIGN.md` reserves. Tapping one opens the page in the default browser. While streaming, a half-arrived citation shows nothing until it's complete.
- **Search results are untrusted.** A turn in which ChatGPT searched counts as having received untrusted content. Confirmations say when they ask because the conversation used results from the web. Links in answers render only for `http`, `https`, `mailto` and `tel`. Any other scheme shows as plain text. From that point, every side-effecting tool confirms even if always-allowed, and the answer stays marked untrusted in later turns' history. The orchestrator learns about the search from the stream, before any tool call that follows it in the same response.
- **When search isn't allowed.** If OpenAI refuses the request because web search isn't allowed for this account or model, the provider sends it once more without web search and doesn't offer search with that model again until the app restarts or the account changes. The user gets an answer, not an error.
- **The privacy copy mentions search.** The ChatGPT welcome sheet and Settings section say that ChatGPT can search the web to answer, and that OpenAI runs those searches.
- **From Siri and Shortcuts.** Search works the same way. The spoken answer leaves out the citation links, so Siri never reads a URL aloud. The returned value keeps them.
- An eval scenario that asks a question needing fresh facts through `--provider chatgpt` and expects a web search.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `providers`: providers declare web search support. The ChatGPT provider offers web search on every request, reports searches and citations as stream events, and drops search once, with a resend, when OpenAI refuses it for the account or model. That resend is a new exception to "doesn't retry on its own".
- `chat`: the conversation says when IBuddy is searching the web, an answer that cited web pages offers a Sources list, and inline citations show as source chips that never show raw markdown while streaming.
- `chatgpt-sign-in`: the welcome sheet and the Settings section say that ChatGPT can search the web.
- `security`: what web search brings into a turn is untrusted content, so it forces confirmation of side effects, which says why, and taints the history after it. Source links open only when tapped. Sources are `http` and `https` only. Links in answers render only for `http`, `https`, `mailto` and `tel`.
- `quick-actions`: answers spoken by Siri leave out citation links.

## Out of scope

- Web search for the on-device model or any non-ChatGPT provider. That is M9's `add-web-search-capability`, which adds a `WebSearchService` backend with its own key.
- Forcing a search (a composer toggle, keyword detection or `tool_choice`), and a setting to turn search off. The person chose "the model decides, always on".
- Domain filters, `user_location`, live versus cached index control, `search_context_size`, image search and the full list of consulted sources (`include: web_search_call.action.sources`). Only cited sources are shown.
- Showing source favicons or previews, which would load remote content on their own.
- Other hosted tools. Plan usage refuses image generation, file search, Code Interpreter and hosted MCP.

No new dependency, so no ADR is needed. The spike's findings go into ADR 0016 as an addendum.

## Impact

- `IBuddyCore`: `ProviderCapabilities.supportsWebSearch`, new `ChatEvent` cases, `ChatRequest.webSearch` (whether to offer it), a `WebCitation` value type, and `ConfirmationRequest.reason`.
- `IBuddyProviders/ChatGPT`: `ResponsesMapping` (adds the tool), `ResponsesStreamParser` (search and citation events), `ChatGPTProvider` (the refused-search resend and per-model memory), `ChatGPTErrorMapping`. New recorded fixtures from the spike.
- `IBuddyAgent`: `Orchestrator` sets `webSearch` from capabilities, turns a search into a status and an untrusted policy change, and collects citations for the turn. `TurnEvent` gains citations.
- `IBuddyServices`: SwiftData schema V4 with an optional sources field on messages (lightweight migration). `ConversationStore` saves and loads them.
- `IBuddyUI` / `IBuddyDesignSystem`: Sources in the answer's action row and long-press menu, `SourceItem`, `SourceRow` and `CitationChip`, a sources sheet, the action row's compact layout, link-scheme filtering and hiding half-arrived links in `MarkdownPreparation`, the confirmation's reason line, and the web-search line in the ChatGPT welcome sheet and Settings. A `ui-reviewer` pass on this proposal was done on 2026-12-19, and its findings are folded in.
- `App/Intents/AskIBuddyIntent.swift`: a spoken dialog without citation links.
- `docs/ARCHITECTURE.md` (flag name), ADR 0016 addendum, `Evals/scenarios`.
- Order: built in parallel with `rework-chat-experience`, but archived after it, because this change's `providers` delta builds on its version of "Providers declare their capabilities".
