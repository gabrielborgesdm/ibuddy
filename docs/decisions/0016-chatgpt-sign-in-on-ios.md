# 0016: Sign in with ChatGPT works on iOS through a loopback redirect

- Status: Accepted (2026-12-18, after the person's go-ahead)
- Date: 2026-12-18
- Change: `add-chatgpt-sign-in`

## Context
IBuddy wants to use GPT models through the user's ChatGPT plan, with no API key. OpenAI's docs describe Sign in with ChatGPT for open-source apps on the user's own device (a loopback redirect and dynamic registration) and, separately, Universal Links with a registered client for native mobile apps. They don't say whether a free open-source iPhone app can use the self-serve path, or with which redirect. The spike (task 1) tested that on a real iPhone, with a throwaway app outside the packages (`Spikes/ChatGPTSignIn`, never merged).

## Decision
**Proceed with option A: the loopback redirect.** IBuddy starts a one-shot listener on `127.0.0.1` with an ephemeral port, signs in with `client_id=dynamic_agent_client` through `ASWebAuthenticationSession`, and uses the `client_id` OpenAI issues from then on. Option B (a registered client and a Universal Link) is not needed and was not tried. No Associated Domains entitlement and no OpenAI review.

## What the spike verified, on a real iPhone
- **Sign-in.** The first sign-in with `dynamic_agent_client` and `agent_name_hint` returned a code and a new `client_id`. The token exchange returned 200 with the scope `chatgpt.tokens.use.direct email offline_access openid profile resource.invoke`. The sheet closed by itself once the app had the callback. iOS showed no local-network prompt, and the listener worked with no `NSLocalNetworkUsageDescription` needed in practice (the spike declared one and it was never shown).
- **Returning sign-in.** Sending the stored `client_id` with no `agent_name_hint` worked, and the same `client_id` came back. Signing in again through `dynamic_agent_client` with the same `ext_agent_host_id` also worked, and issued a new `client_id` each time.
- **Callbacks.** Every callback carries `state` and `iss` (`https://auth.openai.com`), including the declined one. A decline redirects to the listener with `error=access_denied`. Closing the sheet gives no callback, only a cancelled session.
- **Discovery.** Every endpoint is on `auth.openai.com`. PKCE is S256 only. `scopes_supported` lists only the four basic scopes, yet the plan scopes were granted.
- **ID token.** RS256 with a `kid`, `iss` equal to the issuer, `aud` a list that contains the `client_id`, the `nonce` echoed, a 3,600 s lifetime. The plan type is not in the token.
- **Tokens.** The access token lasts 3,600 s. `earliest_refresh_at` is a Unix time in seconds, 54 minutes after issue. A refresh 3,200 s before it was accepted, twice, and rotated the refresh token, issued a new ID token and moved `earliest_refresh_at`.
- **Revocation.** Revoking the refresh token returned 200. The access token stopped working at once: `GET /v1/models` returned 401 with `error.code = "token_revoked"`. A refresh then returned 400 `invalid_grant`, reason `refresh_token_invalidated`.
- **Models.** `GET /v1/models` returned a `models` array. The visible entries (`visibility: "list"`) were `gpt-6-luna` and `gpt-5.6-luna`. Each entry reports `context_window` (272,000), `max_context_window` (872,000), `supports_parallel_tool_calls`, `input_modalities` and `available_in_plans`, which includes `free`.
- **Streaming and tools.** `POST /v1/responses` with `store: false` and `stream: true` worked with no extra header. A function call streamed in, a `function_call_output` went back, and the answer streamed. Two `function_call` items in one answer came back in order and both outputs went back in one request. The event names match the design, plus `response.metadata`, which is ignored. `usage` carries `input_tokens` and `output_tokens`.
- **Unknown model.** 400 with `error.code = "model_not_found"` and `subreason = "model_not_in_accessible_catalog"`.
- **Free account.** A Free account signed in, got the plan scopes, listed models and streamed an answer with a tool call. So a Free plan is not refused. The spec said it would be, and was changed.
- **Some accounts are refused on OpenAI's page.** One account showed `3p_login_workspace_scope_denied` on OpenAI's page and never redirected, so the sheet stayed open until it was closed. The name suggests a workspace policy that blocks outside apps, but the account type was not confirmed. One other sign-in attempt, with a second account, failed at the token exchange with `invalid_grant` and no description. The spike did not isolate that cause.

## What the spike did not verify
- The usage-limit error body, and `subscription_sharing_user_not_eligible`. The Free account never hit a limit, and none of the accounts was refused that way. Both stay hand-built fixtures, taken from OpenAI's docs.
- Replaying encrypted reasoning. `include: ["reasoning.encrypted_content"]` is accepted, but a tool-call turn returned no reasoning item to replay. **`TurnReasoningStore` is dropped from this change.**
- A second personal Plus or Pro account. It was not needed: a refused `client_id` is already handled by clearing it and signing in again with `dynamic_agent_client`.
- The exact cause of the `invalid_grant` on the exchange for the second account. The design's retry covers the symptom, not the cause.

## Consequences
- The design changes: the models list gives the context window, so `RemoteModel` carries it and the provider uses it, with 128,000 as a fallback. The callback's `iss` is checked. The unknown-model code and the `token_revoked` 401 are in the error table. Free plans sign in, so the "needs Plus or Pro" copy goes away. The specs and tasks changed to match (`openspec validate --strict` passes).
- The API's own error says "not supported when using Codex with a ChatGPT account", so plan usage runs through OpenAI's Codex backend. That is a risk: OpenAI can change the path, event names or scopes. Fixtures pin what was seen, and unknown events and error codes fall to safe defaults.
- Free plans have much lower limits, so the "plan limit reached" stop will be common for them.
- The recorded streams (ids and tokens stripped, plus the account-linked `safety_identifier` and `prompt_cache_key`) are the first provider fixtures, in `Packages/IBuddyKit/Sources/IBuddyTestSupport/Fixtures/chatgpt/`. The throwaway spike app was deleted after they were copied.
- Some spike sessions were only deleted from the phone, not revoked, so their refresh tokens stay valid until they expire (30 days) or are disconnected in ChatGPT's settings. The spike's app registrations also remain on the account.

## Addendum (2026-12-19): web search on plan usage

Spike for `add-chatgpt-web-search`, run on the Mac with the evals' signed-in Plus session, model `gpt-6-luna`.

**Verified:**
- **Accepted.** `{"type": "web_search"}` in `tools` streamed normally, alone and next to two `function` tools. The add-chatgpt-sign-in design's "hosted tools aren't" supported is wrong for web search. A refused hosted tool (`image_generation`) came back as 400 `subscription_sharing_unsupported_capability` with `param: "tools"`. Its message says subscription sharing "currently supports only 'web_search', 'clock' …, 'tool_search', and developer-defined 'function' and 'custom' tools".
- **Events.** `output_item.added` opens a `web_search_call` item with no `action`. Then come `response.web_search_call.in_progress`, `.searching` and `.completed`, and `output_item.done` carries `action` with `type: "search"`, `query` and `queries`.
- **Citations.** The text carries inline markdown links like `([apple.com](https://…?utm_source=openai))`, and no other citation markers. `response.output_text.annotation.added` streams a `url_citation` (`url`, `title`, `start_index`, `end_index`) right after the link's text, and the message's `output_item.done` repeats the annotations.
- **Search, then a function call** in one response: the search item comes first, then the `function_call`.
- **No search** for "What is 2 + 2?".
- **Uncited answers.** A weather question searched an internal source (`sources: [{"type": "api", "name": "oai-weather"}]`) and cited nothing.
- **Forcing works.** `tool_choice: {"type": "web_search"}` searched even for "Hello!". It isn't used, because the person chose to let the model decide.
- `include: ["web_search_call.action.sources"]` is accepted. It isn't used either.
- **Cost.** The cited answer reported 8,669 input tokens, against a dozen without search.

**Not verified:** a Free account (none was signed in to the evals), a workspace that turns search off, and several `web_search_call` items in one response. The web-search refusal fixture is hand-built from the real `image_generation` refusal body.

**Decision:** proceed with `add-chatgpt-web-search`. The fixtures are `web-search-*.sse` and `unsupported-tool.400.json` in `Packages/IBuddyKit/Sources/IBuddyTestSupport/Fixtures/chatgpt/`, with ids replaced and the response objects trimmed to id, status and usage.

**Accepted risk (2026-12-19).** Search is a hosted tool: OpenAI runs it, and IBuddy can't confirm or inspect a query before it is sent. Search stays offered in a turn that already holds untrusted content (an earlier search, an attachment, an untrusted tool result). Injected text could get the model to put data from read-only tools into a query, which goes to OpenAI's search, or into a URL for search to open, which reaches that URL's site. Turning search off once a turn is untrusted would close this, but a follow-up in any conversation that had searched could then never search again, which goes against the person's decision that search is always on. The person accepted the risk. What still holds: `cloudAllowed = false` content never reaches ChatGPT, every side-effecting tool after untrusted content confirms, and nothing IBuddy shows from a search is fetched. Revisit if OpenAI exposes the query before it runs, or offers search without `open_page`.

**Addendum (2026-12-19, `add-calendar-plugin`).** The person accepted the same risk with calendar data as the injection source as well as the data that leaks: an invitation, an imported `.ics` file or a shared calendar can carry text that gets the model to put what read-only tools found into a search query. Unanswered invitations are listed without their title or location, which is the cheapest way to put someone else's text into a turn, but accepted invitations and subscribed calendars are not filtered further.

**Addendum (2026-12-20, `add-calendar-plugin`).** Two more risks the person accepted with the model-based tool routing. (1) A ChatGPT turn carries every enabled plugin's tools, including read tools such as `list_events` and `list_reminders`, which need no confirmation, so injected text can try to read the calendar or reminders into a search query without the user having asked about them. Routing ChatGPT turns through the picker would close it, but untrusted content is in most conversations after the first listing or search, so ChatGPT would rarely see every tool. Writes still confirm. (2) The on-device model's first request can be required to call a tool, limited to the picked plugins' tools. If the picker misjudges small talk, that call could be a write tool the user had set to always allow. A plugin's `summary` (at most 200 characters, no line breaks) is what routes it, so it is capped and validated.

**Addendum (2026-12-20, `add-calendar-plugin`, plugins as skills).** The separate picker is gone ([0020](0020-plugins-as-skills.md)), and the person's two decisions were revised with it. (1) Unchanged: a ChatGPT turn carries every enabled plugin's tools, read tools included, and the risk is accepted. (2) The second risk is reduced and accepted: the on-device model's first request is required to call a tool, but it can always call `reply`, so no call is forced into a plugin, and "Always allow" is off by default and revocable in Settings → Plugins. A new exposure is accepted too: the on-device model now chooses plugins while seeing the whole conversation, so text injected through an attachment or an event can get it to open a plugin and read it without asking. The data is shown and saved, and a later ChatGPT turn may send it as the data policy allows; writes after untrusted content still confirm.
