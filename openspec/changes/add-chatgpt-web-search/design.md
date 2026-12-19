# Design

## Context

See proposal.md (Why). The state this design builds on:

- `ChatGPTProvider` (`IBuddyProviders/ChatGPT`) sends `POST /v1/responses` with `store: false` and `stream: true`. `ResponsesMapping` translates the offered `ToolDefinition`s to `function` tools only. `ResponsesStreamParser` turns stream events into `ChatEvent.text`, `.toolCall` and `.finished`, and ignores unknown events. So today a `web_search_call` or an annotation would be dropped silently.
- OpenAI's Sign in with ChatGPT "Preview limitations" page (read 2026-12-18) lists web search as supported on plan usage, "subject to model and account/workspace policy". It lists `max_tool_calls` among the refused fields. It says nothing about `tool_choice` or `include`. A refused feature comes back as `subscription_sharing_unsupported_capability` (400), and OpenAI says to "inspect `error.param` and remove the unsupported … tool", not to resend the same body. The archived `add-chatgpt-sign-in` design said hosted tools aren't supported. That was too broad, and the spike settles it.
- From OpenAI's web search guide: the tool is `{"type": "web_search"}`. With `tool_choice: "auto"` (the default) the model decides. A search shows up as a `web_search_call` output item (`status` in_progress → searching → completed, `action.type` `search` with `query`, or `open_page` / `find_in_page`). Citations are `url_citation` annotations on `output_text` (`url`, `title`, `start_index`, `end_index`), and OpenAI requires them to be shown as visible, clickable links. In practice the answer text also carries inline markdown links at those ranges. The spike confirms this for plan usage.
- The agent already tracks untrusted content per turn through `EffectivePolicy` and `TurnEvent.policyChanged`. Saved messages keep `containsUntrusted`, and `ConversationHistory` re-applies it to later requests. `TurnEvent.toolStatus(String)` drives the one-line tool status from `rework-chat-experience`.
- `ChatGPTProvider` takes closures from `ChatGPTAccount` for per-account model state (`isOffered`, `modelRejected`), wired in `App/AppEnvironment.swift`.
- SwiftData is at schema V3 (`IBuddyServices/Persistence/SchemaV3.swift`). Each version so far has added optional properties, using lightweight migrations.
- `ChatEvent` (`IBuddyCore`) is switched over exhaustively in `Orchestrator+Asking`, `AppleFoundationModelProvider`, `MockProvider` and the evals runner.

## Goals / Non-Goals

**Goals:**
- One way into a turn for anything search brings: provider events, in stream order, that the orchestrator turns into a status, a policy change and citations. The UI and the intent never learn about OpenAI.
- The untrusted mark is in place before any tool call that follows a search in the same response.
- A later provider with its own built-in search (Anthropic, for example) can reuse the flag, the events and the UI unchanged.

**Non-Goals:**
- A provider-independent search tool. `WebSearchService` stays as it is, for M9.
- Replaying `web_search_call` items to OpenAI on later requests. With `store: false` there's nothing to refer back to. The answer text carries what the model learned.

## Decisions

### D1. Spike before anything else

A small Swift package in the scratchpad (never the repo) uses the evals' ChatGPT session in the Mac's login Keychain. It streams web search alone, web search with two function tools, a prompt that needs no search, a cancel mid-search, a refused hosted tool, forced search, and `include` sources. The raw streams were scrubbed into `Sources/IBuddyTestSupport/Fixtures/chatgpt/web-search-*.sse` and `unsupported-tool.400.json`.

**Done 2026-12-19, outcome: proceed.** See the ADR 0016 addendum. Plan usage accepted the tool on `gpt-6-luna`, with and without function tools. The refusal message lists `web_search` among the tools subscription sharing supports. The text carries inline `([site](url?utm_source=openai))` links and no other citation markers. Each link's `annotation.added` streams right after its text. The query arrives only on the item's `output_item.done`. A weather search used an internal source (`oai-weather`) and cited nothing. `tool_choice: {"type": "web_search"}` forces a search, which isn't used here. Not checked: a Free account, and several `web_search_call` items in one response.

### D2. `supportsWebSearch` on `ProviderCapabilities`, `webSearch` on `ChatRequest`

`IBuddyCore`: `ProviderCapabilities.supportsWebSearch: Bool = false`, and `ChatRequest.webSearch: Bool = false`. The orchestrator sets `webSearch = capabilities.supportsWebSearch`, so the provider sends the tool only when asked ("the agent SHALL NOT ask for a feature it doesn't declare"). Evals and tests can turn it off per request.

The flag is named `supportsWebSearch`, not `nativeWebSearch`, to match `supportsVision` and `supportsToolCalling`. `docs/ARCHITECTURE.md` is updated to match.

*Alternative:* the provider always adds the tool on its own. That's simpler, but it hides a capability from the agent and from the contract suite, and the next provider would repeat the decision.

### D3. Stream events

`IBuddyCore`, two new `ChatEvent` cases:

- `.webSearch(WebSearchActivity)`, where `WebSearchActivity` is `.started` or `.finished(query: String?)`. The spike showed the query only arrives when the search finishes.
- `.citation(WebCitation)`, where `WebCitation` is a `Sendable, Hashable, Codable` value with `url: URL` and `title: String`.

`ResponsesStreamParser`:
- `output_item.added` of type `web_search_call` emits `.started`. The item has no `action` yet.
- `output_item.done` of that type emits `.finished(query:)` with `action.query`. The `web_search_call.in_progress`, `.searching` and `.completed` events add nothing and are ignored. The status doesn't show the query in this change anyway (see D5).
- `response.output_text.annotation.added` with a `url_citation` becomes `.citation`, deduplicated by URL without its fragment within the response, keeping only `http`/`https` URLs. The message item's `output_item.done` repeats the annotations, and they're deduplicated the same way, so a stream that skips `annotation.added` still yields its citations.
- Text is passed through unchanged, so inline citation links stay in the answer.

`ProviderContract` (`IBuddyTestSupport`) gains a check: a provider that doesn't declare web search never emits `.webSearch` or `.citation`.

**Semver:** adding enum cases is source-breaking for exhaustive switches. `IBuddyPluginSDK` re-exports Core, but no plugin API takes or returns `ChatEvent`, so plugins aren't affected. This is pre-1.0, so a minor bump, and every switch in the repo gets the new cases (listed in Context).

### D4. The ChatGPT request

`ResponsesMapping.body(for:model:webSearch:)` appends `{"type": "web_search"}` after the function tools when `webSearch` is true. It sends no `tool_choice` (the default is auto), no `include` and no `max_tool_calls` (refused). No other option is set (Out of scope).

### D5. Orchestrator: status, untrusted mark, citations

`IBuddyAgent`, in the response loop of `Orchestrator+Asking`:
- **A run of searches is one step.** A response can hold several `web_search_call` items (`search`, `open_page`, `find_in_page`). On the first `.webSearch(.started)` of a run: first raise the turn's policy to untrusted and emit `.policyChanged`, then emit `.toolStatus(ToolStatusText.searchingWeb)` ("Searching the web…", localized). Later `.started` and `.finished` events in the run change nothing on screen. The order matters. The confirmation check for a `.toolCall` later in the same stream reads that policy, and events are handled one at a time in stream order, so no tool call can slip past.
- The run ends at the next text fragment, tool call or `.finished(usage)`. Text closes the status the way text does today. A tool call replaces it with that tool's status. An end with neither emits a new `TurnEvent.toolStatusEnded`, which brings back the thinking indicator (the same path as `.toolFinished`, without a `ToolRun`).
- A search that starts after the answer's first words doesn't close the open answer. `ChatView` shows the status line in place of the `StreamingMarker` under the text, and the text continues in the same answer.
- On `.citation`: pass it on as `TurnEvent.citation(WebCitation)`. The provider reports each page once per response; `TurnRecorder` and `ChatModel` each keep the turn's ordered list, deduplicated by page across responses.
- `ChatModel` doesn't announce a status equal to the one already showing, so VoiceOver says "Searching the web" once per run.

The status doesn't show the query. The query can be long, it is the model's wording rather than the user's, and showing it raises questions (VoiceOver length, truncation) this change doesn't need to answer.

*Alternative:* model the search as a synthetic `ToolCall` so the existing tool path handles it. Rejected, because the tool path runs confirmation, routing and `ToolRun` recording for something IBuddy doesn't execute.

### D6. Saving sources

`IBuddyServices`: schema V4 adds `MessageRecord.sources: Data?` (an encoded `[WebCitation]`), a lightweight migration like V2 and V3. `TurnRecorder` saves the turn's citations on the turn's last assistant message that has text, which is the one that shows the action row. That happens when the turn finishes, is stopped or ends in a provider stop card. If no message has text, the citations are dropped. `ConversationStore` decodes them into the message model the UI reads. Citations aren't put into `ChatMessage` or sent back to the model. The answer text already carries them.

The assistant messages of a searched turn are saved with `containsUntrusted = true` through the existing policy path, so "Untrusted history taints the next turn" applies with no new code.

### D7. Refused search: one resend, remembered per model

`ChatGPTErrorMapping` maps `subscription_sharing_unsupported_capability` with `error.param == "tools"` to a new `.dropWebSearchAndRetry` action, but only when the request offered web search. Otherwise it maps to `.fail(.unknown)`, as today. The spike showed the refusal names the tool only in `message`, and that message also lists `web_search` among the supported tools, so matching on the text would be wrong. IBuddy offers only `function` tools besides web search, and those are always supported, so a `tools` refusal of a request with web search can only be about search. If it were ever about something else, the resend fails the same way and the turn fails, so nothing loops. The provider resends once without the tool, then calls a new `webSearchRefused(slug)` closure.

`ChatGPTAccount` (`IBuddyServices`) keeps an in-memory set of refused slugs, cleared on sign-out and on sign-in with a different account, and exposes `allowsWebSearch(slug)`. `capabilities(forModel:)` reports `supportsWebSearch = allowsWebSearch(slug)`, so after a refusal the agent simply stops asking. The two exceptions (token renewal, refused search) can each happen once per request, and they never repeat.

The set isn't persisted, so a workspace that later allows search gets it back after a restart.

### D8. Sources UI

`IBuddyUI` / `IBuddyDesignSystem`, through the `ui-component` skill. Reviewed by `ui-reviewer` on 2026-12-19.

- **Action row.** Sources (SF Symbol `link`) is inserted before Copy: model label, Sources, Copy, Share. So Copy and Share keep their place at the trailing edge. The row uses `ViewThatFits`: labeled buttons, then Sources alone icon-only, then the same with the model label allowed to wrap (so Copy and Share keep their labels and place; the 375-point xxxLarge snapshot showed the all-icons fallback moving Copy, and Sources icon-only alone still missed by a few points there), then icon-only buttons (with the labels kept for VoiceOver and Voice Control), then the existing vertical layout at accessibility sizes. `AnswerActionsContent` gains `sourceCount: Int` and `onShowSources: (() -> Void)?`. The visible label is "Sources", `accessibilityValue` is the count, and `accessibilityInputLabels(["Sources"])` makes Voice Control's "Tap Sources" work. Sources is also in the answer's long-press menu, next to Copy and Share. When a turn with sources finishes, VoiceOver says "Answered, with 3 sources".
- **Rows.** `IBuddyDesignSystem` can't see `WebCitation` (it doesn't import Core), and `IBListRow` isn't a link. So it gains `SourceItem` (plain values: `title`, `host`, `url`) and `SourceRow`, documented in DESIGN.md and DocC. `SourceRow` is a button with the link trait. It shows the title (`.body`, in full at every size: the accessibility audit flags a line limit as clipped text), then the host (`.subheadline`, secondary), and a trailing `arrow.up.right` hidden from VoiceOver. The hint is "Opens in a browser". Long-press offers Copy Link and Share. The host always comes from the URL, without `www.`, never from the title, because the title is untrusted. A source with an empty title shows the host as its title and the path as the second line. `ChatModel` maps `WebCitation` to `SourceItem`.
- **Sheet.** A `NavigationStack` titled "Sources" with a close button (`Button(role: .close)`) and a standard `List` on the system sheet background, with no `ibSurface` or glass on the rows. Medium and large detents, with the drag indicator visible. Which answer's sources are shown is held in `ChatModel`, not in the view.
- **Opening.** A tapped source or chip opens through SwiftUI's `openURL`, so iOS opens it in the user's default browser. The person chose this over an in-app browser. iOS still hands an address that an installed app claims as a universal link (YouTube, for example) to that app. IBuddy has no say in that.
- **Nothing is fetched** to show the list: no favicons, no previews.
- **Inline citations** become `CitationChip`s (D13).

### D10. Links in answers

`MarkdownPreparation` (`IBuddyDesignSystem`) gains two rewrites before rendering:
- A link whose scheme isn't `http`, `https`, `mailto` or `tel` is replaced by its text, so it renders as plain text and taps do nothing. `mailto` and `tel` stay links, because the system confirms before sending or calling.
- While streaming, a trailing citation that hasn't finished arriving (`([` up to the end, with no closing `))` yet) is hidden, so no bracket or partial address flashes. It appears as a chip once complete. Any other trailing link that hasn't finished shows only its text.

The spike saw no citation marker characters outside the markdown links, so no other cleanup is needed.

### D13. Citation chips

A citation is a parenthesized web link right after the cited text, `([label](http…))`, which is how the spike's answers write them. It shows as a `CitationChip`, the component `docs/DESIGN.md` reserves.

- **Component** (`IBuddyDesignSystem`). `CitationChip(host:url:)` is a capsule with the site in `.caption` semibold, primary text on a tinted fill (`IBColor.brandTint.opacity(0.12)`; the tint as text on that fill is 3.75:1, under AA), and at least 44 points of hit area through `contentShape` padding. It's a button with the link trait. VoiceOver reads "Source: apple.com, link" and Voice Control uses the host. Long-press offers Copy Link and Share. It uses no glass, because it sits on the answer's surface. The host comes from the URL without `www.`, never from the label, as in `SourceRow`.
- **Placement.** MarkdownUI can't put a view inside a run of text: a linked inline image renders as plain text. So chips go at the end of the paragraph that cites them, in a wrapping row right under that paragraph's last line. This works inside list items and quotes too, because their text is paragraphs. `IBMarkdownTheme`'s paragraph style reads the paragraph's markdown (`configuration.content.renderMarkdown()`), takes the citations out with `Citations.extract(_:)`, and renders the rest plus the chips. If there are no citations, it renders `configuration.label` unchanged, so other answers render exactly as today. The inner `Markdown` uses a copy of the theme without the paragraph rule, so it can't recurse.
- **Deduplication.** A paragraph that cites the same address twice shows one chip.
- **Selection and copying.** Copy and Share for the answer keep the original markdown, links included. Selecting text in a paragraph doesn't select the chips.
- **Streaming.** A half-arrived citation is hidden by `MarkdownPreparation` (D10). The chip appears when the citation completes, without animation under Reduce Motion, and with a short fade otherwise.

*Alternatives:* (a) the citation as a styled inline run (tinted background, smaller font). It stays in place, but MarkdownUI styles every link the same way, so the only way to tell citations apart is to borrow inline code's style, which reads as code. (b) An image of the chip as an inline image. MarkdownUI drops the link around it, so it couldn't be tapped or reached with VoiceOver.

### D11. Confirmations say why they ask

`ConfirmationRequest` (`IBuddyCore`) gains `reason: ConfirmationReason?`, with one case, `.untrustedContent`, and a default of `nil`. `ConfirmationPolicy` sets it when untrusted content forces a confirmation of a tool the user always-allowed. `ConfirmationCard` and the Siri confirmation add one line: "Asking because this conversation used results from the web or from an attachment." The line is general on purpose, because attachments force confirmations the same way.

### D12. Privacy copy

The ChatGPT welcome sheet and the signed-in Settings section add: "ChatGPT can search the web to answer. OpenAI runs these searches." Accounts that already accepted the welcome see it in Settings only.

### D9. Siri dialog without links

`App/Intents/AskIBuddyIntent.swift` builds the dialog from a new `SpokenAnswer.plain(_:)` in `IBuddyAgent`, which is pure and testable. It removes parenthesized citation links (`([domain](url))`) entirely, replaces other markdown links with their text, and removes bare URLs. `value` keeps the original markdown.

### Module and layer check

| New or changed | Module | Layer rule |
|---|---|---|
| `ProviderCapabilities.supportsWebSearch`, `ChatRequest.webSearch`, `ChatEvent.webSearch/.citation`, `WebSearchActivity`, `WebCitation`, `ConfirmationRequest.reason`, `ConfirmationReason` | `IBuddyCore` | Foundation only ✅ |
| Mapping, parser, refused-search action | `IBuddyProviders` | Core only ✅ |
| Status, policy raise, `TurnEvent.citation`, `toolStatusEnded`, `SpokenAnswer` | `IBuddyAgent` | No SwiftUI ✅ |
| Schema V4, `MessageRecord.sources`, `ChatGPTAccount.allowsWebSearch` | `IBuddyServices` | No UI ✅ |
| `SourceItem`, `SourceRow`, `CitationChip`, `Citations.extract`, `MarkdownPreparation` rewrites, the paragraph style, the action row's layouts, the confirmation reason line | `IBuddyDesignSystem` | SwiftUI + MarkdownUI only, with no Core types ✅ |
| The sources sheet, the `WebCitation` → `SourceItem` mapping, the welcome and Settings copy | `IBuddyUI` | UI never imports Providers ✅ |
| Contract check | `IBuddyTestSupport` | Core + Testing ✅ |

`IBuddyPluginSDK` public API: unchanged, apart from what it re-exports from Core (D3, and `ConfirmationRequest.reason`, which is additive with a default).

## Risks / Trade-offs

- [The Codex backend path and event names can change without notice] → Fixtures pin what the spike saw. Unknown events are ignored, so a renamed event degrades to "no status, no Sources" while the answer still works. The ADR addendum records the date.
- [Search makes every ChatGPT turn that searches ask for confirmation of writes, even always-allowed ones] → Intended: page content could tell the model to create or send things. The extra prompt appears only on turns that searched.
- [An injection could use search to send data out: in an untrusted turn, injected text could get the model to put what read-only tools found into a query (to OpenAI's search) or a URL for search to open (to that site), and a hosted search never asks first] → Accepted by the person (security review, 2026-12-19) instead of turning search off for the rest of a conversation that has searched. `cloudAllowed = false` content still never reaches ChatGPT. Recorded in `docs/SECURITY_MODEL.md` and the ADR 0016 addendum.
- [The model may not search when the user asks it to] → Accepted by the person (no forcing). An eval tracks how often a clearly fresh-facts question searches. If it's poor, a later change can add forcing.
- [Search adds latency and uses more of the plan] → Visible through the status line. Out of IBuddy's control beyond not forcing searches.
- [The inline citation format may differ on plan usage (no inline links, only annotations)] → Sources still lists them, so the requirement "shown and clickable" holds through the sheet. Inserting links into the text is avoided on purpose, because it would break `start_index`/`end_index` and the "text as OpenAI wrote it" scenario.
- [The spike couldn't trigger a refusal of web search itself, only of another hosted tool (`image_generation`)] → The web-search refusal fixture is hand-built from that real body. The rule (D7) keys on `param: "tools"`, not on the message, so a different message doesn't matter.
- [A search uses a lot more of the plan: the spike's one-search answer reported 8,669 input tokens against a dozen without search] → It's the model's call and OpenAI's accounting. It doesn't touch IBuddy's context budget, because search results never enter our history.

## Migration Plan

Schema V4 is a lightweight migration (one optional property). Rollback: an older build can't open a V4 store, the same as with earlier versions, so TestFlight builds only go forward. Archive `rework-chat-experience` before this change, because the `providers` and `chat` deltas build on it.

## Open Questions

- Whether the Free plan gets search. The spike only had the Plus account signed in to the evals. This doesn't change the design, because a refusal goes through D7 either way. It's checked in Try it if a Free account is available.
