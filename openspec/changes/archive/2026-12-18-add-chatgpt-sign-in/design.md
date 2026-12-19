# Design

## Context

See [proposal.md](proposal.md) for why, and the deltas under [specs/](specs/) for the behavior.

Where the code is today:

- `LLMProvider`, `ProviderCapabilities`, `ProviderAvailability`, `UnavailableReason` and `ProviderError` live in `IBuddyCore`. `finishTurn(_:)` already exists so a provider can drop per-turn state.
- `IBuddyProviders` may import only Core (and FoundationModels). `SecretStore` and `HTTPClient` are declared in `IBuddyPluginSDK/Plugin/PluginContext.swift`, so a provider can't use them today. `HTTPClient.send` returns the whole body, which can't stream.
- `URLSessionHTTPClient` (Services) redacts auth headers and drops query strings in its logs. `KeychainSecretStore` namespaces each owner under `<prefix>.<namespace>`. `SystemKeychain` uses the shared access group and `AfterFirstUnlockThisDeviceOnly`.
- `Orchestrator` gets a fixed `[any LLMProvider]` at init. Today it falls back once, on `.network` or `.unavailable(_)` before any output, and moves a turn on-device when restricted content arrives. It emits `TurnEvent.providerChanged(id)`, which `TurnRecorder` saves and `ChatModel` ignores. This change makes a stop the initial behavior, and keeps the automatic switching only in the mode that names it (see "Stopping instead of switching").
- A turn that runs out of time ends with `TurnOutcome.needsHandoff(TurnCheckpoint)`. The checkpoint holds every completed tool call and its result, and `TurnRunner.resume` continues from it without running any tool twice.
- Per [ADR 0012](../../../docs/decisions/0012-process-boundaries.md), `AskIBuddyIntent` runs only in the app's process, and extensions never run models. So all token use and renewal happen in one process.
- `UserPreferences` (app group defaults) holds `routingMode` and `defaultProviderID`. Settings → Providers lists providers and picks the default ("Preferred model", where `nil` shows as "Automatic" and means on-device). `RoutingMode` has `fallbackChain` ("Preferred, then on-device, then others", today's default when unset), `userDefault` ("Only the preferred model") and `onDeviceOnly`. For `userDefault`, `ModelRoutingPolicy` returns only the chosen provider (or the on-device one), and an unavailable candidate ends in a thrown `RoutingFailure` with one `Issue` per provider.
- `ProviderCapabilities.knowledgeCutoff` is already optional, and `ProviderError.rateLimited` carries no retry delay. The orchestrator already collects several tool calls from one response.

What OpenAI documents for **Sign in with ChatGPT plan usage** (developers.openai.com/siwc, read 2026-12-18; some of it came from summaries and is confirmed by the spike):

- **Eligibility:** the documented self-serve path is for "open-source and locally hosted apps". Paid or remotely hosted apps go through an interest form, and website sign-in is limited to selected commercial partners. Plan usage is documented as needing a Plus or Pro plan, but the spike showed a Free account is granted it too (see ADR 0016). Usage counts against the plan's limits. The Plus five-hour limit is shared across apps, and users can cap each app's weekly share.
- **OAuth:** authorization code with PKCE (S256) and OpenID Connect, discovered from `https://auth.openai.com/.well-known/openid-configuration`. The authorize request carries `client_id=dynamic_agent_client` the first time (with `agent_name_hint`), then the issued `client_id`. It also carries `ext_agent_host_id` (a stable per-device id such as `urn:uuid:…`), `response_type=code`, an exact `redirect_uri`, `scope=openid profile email offline_access resource.invoke chatgpt.tokens.use.direct`, `resource=https://api.openai.com/v1`, `state`, `nonce` and `code_challenge`. The callback returns `code`, `state` and the issued `client_id`. The token exchange is form-encoded with no client secret.
- **Redirects:** the open-source flow documents a loopback callback (`http://127.0.0.1:<port>/auth/callback`, only the port may change, never `localhost`). The native-mobile page documents Universal Links with a *registered* public client (OAuth apps → Register → Submit for review) and `ASWebAuthenticationSession`. Embedded web views may be rejected. Whether a free open-source iPhone app can use the self-serve dynamic path, and with which redirect, **is not stated**.
- **Tokens:** the access token lasts 3,600 s. The refresh token lasts 30 days and rotates on every refresh, so refreshes must be serialized. The token response carries `earliest_refresh_at`. Refresh errors `invalid_grant`, `invalid_refresh_token`, `token_expired`, `refresh_token_expired`, `refresh_token_invalidated` and `refresh_token_reused` mean "sign in again". Revocation posts the refresh token to the discovered `revocation_endpoint`. OpenAI doesn't notify the app when the user disconnects it in ChatGPT's settings.
- **Inference:** `POST https://api.openai.com/v1/responses` with `Authorization: Bearer`, always `store: false` and `stream: true`, the system text as `instructions`, and none of `temperature`, `top_p`, `max_output_tokens`, `metadata`, `prompt`, `user`, `previous_response_id` or `truncation`. Function tools are supported; hosted tools aren't. Models come from `GET /v1/models`, whose `models[]` entries have `slug`, `display_name` and `visibility` (keep `"list"`).
- **Errors:** `subscription_sharing_usage_limit_exceeded` (429, and also as `response.failed` mid-stream), `subscription_sharing_user_not_eligible` (403), `subscription_sharing_usage_unavailable` and `subscription_sharing_user_unavailable` (503), `subscription_sharing_unsupported_capability` (400, with `error.param`), `subscription_sharing_route_not_supported` (403), `subscription_sharing_invalid_user` (401), `chatpass_v2_scope_not_authorized` and `chatpass_v2_invalid_authorization_context` (403). Plan-usage errors stop inference: OpenAI never switches billing.
- **UI guidelines:** a **Continue with ChatGPT** button in the approved format, a welcome modal only on the first sign-in with plan usage, "Using ChatGPT plan" near the model selector, and **Manage usage** linking to `https://chatgpt.com/settings/usage` (the primary action on a usage-limit error). Tokens never go in URLs, logs or analytics.

## Goals / Non-Goals

**Goals:**

- Find out on a real iPhone, cheaply and before anything else is built, whether this path works for IBuddy.
- A sign-in, renewal and sign-out flow that can't leak or lose tokens, and that works from Siri and the Action Button.
- A provider tested entirely against recorded fixtures, with no network in tests.
- Plumbing (tokens in Core, streaming HTTP, typed reasons) that later key-based providers can reuse unchanged.

**Non-Goals:**

- A provider list that changes at runtime. There is exactly one ChatGPT provider, always registered, and unavailable while signed out.
- A per-model table of context windows. The models endpoint reports them (see Decisions).

## Decisions

### 0. Spike first, and how the sign-in comes back to the app

The docs leave open the one thing that decides feasibility: which redirect a native iPhone app may use on the self-serve path. The spike (task 1) tries two candidates in order, on a real iPhone, with a throwaway target outside the packages:

- **A. Loopback (preferred, no server, no review).** IBuddy starts a one-shot HTTP listener on `127.0.0.1` with an ephemeral port (`Network.framework`, `NWListener` bound to the loopback interface only), and passes `http://127.0.0.1:<port>/auth/callback` as `redirect_uri` with `client_id=dynamic_agent_client`. It opens the authorize URL in `ASWebAuthenticationSession` (via SwiftUI's `webAuthenticationSession`), with an ephemeral browser session turned off so the user's ChatGPT login is reused. When the sheet's browser loads the callback, the listener reads the one request, answers with a tiny "You can return to IBuddy" page, stops, and the app dismisses the sheet. The sheet is in front of IBuddy, so the app is active and its listener can accept the connection. The spike also checks that loopback triggers no local-network permission prompt.
- **B. Universal Link (fallback).** A registered public client with the redirect `https://<project domain>/auth/chatgpt/callback`, an `apple-app-site-association` file served from the project's GitHub Pages site, the Associated Domains entitlement, and `ASWebAuthenticationSession` with an `.https(host:path:)` callback (iOS 17.4+). This needs OpenAI's OAuth app review and is only tried if A is refused.

The spike passes when it signs in with a ChatGPT account, lists the models, and streams a Responses API answer that makes one function call and continues after the call's output. It also records: which redirect worked, whether any extra header (such as an account id) was needed, whether `include: ["reasoning.encrypted_content"]` is accepted, the hosts of every endpoint in the discovery document, the error body for an unknown model slug, what the callback carries when the user declines, whether a second account can sign in with the `client_id` issued to the first (and whether that `client_id` is per account), whether a refresh before `earliest_refresh_at` is accepted, what a Free account gets (a grant without `chatgpt.tokens.use.direct`, or `subscription_sharing_user_not_eligible` on the first model-list call), if one is available, and the exact error body when the plan limit is reached (if it can be produced). The outcome becomes **ADR 0016: ChatGPT sign-in on iOS**. If neither A nor B works, the change stops, the ADR records why, and the proposal is withdrawn. The specs don't depend on which of A or B wins: only the callback receiver and the App's entitlements do.

### Layers and modules

Each new type is in the lowest layer that can hold it. All of it follows the layer rules in AGENTS.md.

| Module | New or changed | Imports |
|---|---|---|
| `IBuddyCore` | `SecretStore` and `HTTPClient` move here, unchanged. New `HTTPClient.lines(for:)` with a default. `AccessTokenSource` protocol (`accessToken()`, `renewAfterRejection(of:)` and `endSession(_:)`, see "Renewal"; throwing `ProviderError`). `UnavailableReason.signedOut`, `.planNotEligible`, `.usageLimitReached`, `.serviceUnavailable`. `RemoteModel` (`id`, `displayName`, `contextWindow`). `RoutingMode` lists `userDefault` first | Foundation only |
| `IBuddyPluginSDK` | Nothing new. `PluginContext` keeps referring to `SecretStore` and `HTTPClient`, now from Core through the re-export | Core, DesignSystem |
| `IBuddyServices` | `ChatGPTAccount` (actor): discovery, PKCE, state and nonce, the authorize URL, the code exchange, ID-token checks, Keychain storage, the serialized refresh, sign-out with revocation, the model list, and an observable `state`. It conforms to `AccessTokenSource`. `JWTVerifier` (RS256 via `Security`, JWKS from discovery). `LoopbackCallbackReceiver` (`Network`), or nothing if the spike picks B. `URLSessionHTTPClient.lines(for:)` and the cross-host redirect rule. `IBuddySchemaV2` with a lightweight migration stage from V1 (see "A conversation that stays on-device") | Core, PluginSDK, Foundation, Security, Network |
| `IBuddyProviders` | `ChatGPT/ChatGPTProvider`, `ChatGPT/ResponsesMapping`, `ChatGPT/ResponsesStreamParser`, `ChatGPT/ChatGPTErrorMapping`, `Shared/SSEParser` | Core only |
| `IBuddyAgent` | `TurnOutcome.providerStopped(ProviderStop)`. `ProviderStop` holds the provider, a `StopReason` (`.unavailable(UnavailableReason)`, `.network`, `.rateLimited`, `.modelNotOffered` or `.dataMustStayOnDevice`), the offered provider (if any), the `RoutingFailure.Issue` list when nothing can be offered, and a `TurnCheckpoint`. `ModelRoutingPolicy.decide` also returns the offer, and takes the conversation's `staysOnDevice` mark. The orchestrator stops instead of switching, except before any output in `fallbackChain` mode. `TurnRunner.resume` gets a `provider:` parameter. `TurnRecorder` saves the stop, retires its actions when a later message is sent, and marks a conversation that stays on-device | Core, PluginSDK, Providers, Services |
| `IBuddyUI` | `ChatGPTSettingsModel` and `ChatGPTSettingsSection` (sign-in button, account, model picker, "Using ChatGPT plan", Manage usage, Sign out), `ChatGPTWelcomeSheet`, a `ProviderStopCard` in `ChatModel` and `ChatView` (the reason, the fix and the offered provider), and the routing picker with "Only the preferred model" first | Agent, PluginSDK, DesignSystem, Services (never Providers), AuthenticationServices for SwiftUI's `webAuthenticationSession` |
| `App` | `AppEnvironment` builds `ChatGPTAccount` and registers `ChatGPTProvider` after the Apple provider. Entitlements only for option B | everything |

`ChatGPTProvider` knows nothing about OAuth. It asks the injected `AccessTokenSource` for a token at the start of each `stream`, reads the chosen model through an injected `@Sendable () -> String?`, and reports a rejected model through an injected `@Sendable (String) async -> Void` that the App wires to `ChatGPTAccount.refreshModels(rejecting:)`. `availability()` asks the account for its stored state without touching the network: `.unavailable(.signedOut)` with no session, `.unavailable(.planNotEligible)` when the last session ended because the plan isn't eligible, `.unavailable(.missingConfiguration)` while no model is chosen or the welcome sheet hasn't been accepted (see "Settings UI"), and `.available` otherwise. It never reports `.usageLimitReached` or `.serviceUnavailable` ahead of time: those come only from a request. `ChatGPTAccount` lives in Services so the UI can drive it without importing Providers.

### PluginSDK surface and semver

Moving `SecretStore` and `HTTPClient` to Core is **source compatible** for plugins: `IBuddyPluginSDK` re-exports Core with `@_exported import IBuddyCore`, so `import IBuddyPluginSDK` still sees both names. Only a fully qualified `IBuddyPluginSDK.SecretStore` would break, and no plugin uses one. `lines(for:)` has a default implementation that buffers through `send`, so existing conformers keep compiling. The four new `UnavailableReason` cases are visible through the re-export: an exhaustive `switch` in a plugin would need a `default`, and no plugin has one. `RoutingMode` keeps its three cases and raw values. Only their order in `allCases` and the default when unset change, and no plugin reads them. **Minor** SDK bump. Record it in the changelog and DocC "What's new".

### Session storage

- Keychain, through `KeychainSecretStore(namespace: "openai.chatgpt", servicePrefix: "dev.ibuddy.account")`, so the Keychain service is `dev.ibuddy.account.openai.chatgpt`. Plugins always use `dev.ibuddy.secrets.<plugin id>`, so no plugin id can reach these items. The accounts: `refresh_token`, `access_token` plus its expiry and `earliest_refresh_at` (one JSON item), `id_token`, `email`, and the non-secret `client_id`, `host_id` and `account` (the ID token's `sub`, kept to recognize the same account later).
- `host_id` is `urn:uuid:<UUID>`, created once before the first sign-in and never changed. Keychain items survive a reinstall, so a reinstall doesn't register a new app on the account either.
- In `UserPreferences`: `chatgpt.model` (the chosen slug), `chatgpt.welcomeShown`, `chatgpt.endReason` (why the last session ended, for Settings) and `chatgpt.installed`.
- **Reinstall.** The app group's defaults are deleted with the app, but Keychain items aren't. On launch, if `chatgpt.installed` is missing and tokens are in the Keychain, the account revokes them best-effort, deletes the tokens and `email`, keeps `client_id`, `host_id` and `account`, and then sets `chatgpt.installed`. The app starts signed out, with no stale model or welcome state.
- **A different account.** After a sign-in, if the ID token's `sub` differs from the stored `account`, the account clears `chatgpt.model` and `chatgpt.welcomeShown` before picking a default, then stores the new `sub`. Whether the stored `client_id` can be reused for that account comes from the spike. If it can't, IBuddy can't tell in advance which account will sign in, so a `client_id` that OpenAI refuses during sign-in is cleared, and the sign-in is retried once with `dynamic_agent_client`.
- Sign-out deletes the tokens and `email`, and keeps `client_id`, `host_id` and `account` (security spec).

### Sign-in

`ChatGPTAccount.beginSignIn() -> SignInAttempt` fetches discovery (cached for the app's life) and checks it: `issuer` must be exactly `https://auth.openai.com`, and `authorization_endpoint`, `token_endpoint`, `revocation_endpoint` and `jwks_uri` must be `https` URLs on that host (the spike confirms the real hosts; if one differs, the allowed list is pinned to what the spike saw, never taken from the document). A document that fails is discarded, and sign-in fails before anything is sent. It then creates a fresh `state`, `nonce` and PKCE verifier, starts the callback receiver (A) or prepares the Universal Link match (B), and returns the authorize URL and the callback. Only one attempt can be in progress, and a new one cancels the old. `ChatGPTSettingsModel` opens the URL with SwiftUI's `webAuthenticationSession` and hands the callback URL to `ChatGPTAccount.completeSignIn(callback:)`, which:

1. Rejects a callback with no attempt in progress, with a `state` that doesn't match (constant-time compare), or with an `iss` that isn't the discovery issuer (the spike saw `iss` on every callback, including the declined one). The attempt's values are single-use. A callback with a matching `state` and `error=access_denied` ends the attempt as `.declined` ("IBuddy wasn't given access"). Any other `error` ends it as `.failed`.
2. Exchanges `code` with `grant_type=authorization_code`, the issued `client_id`, `code_verifier`, the same `redirect_uri` and `resource`.
3. Verifies the ID token: RS256 signature against the discovery `jwks_uri` keys (by `kid`), `iss` equal to the discovery issuer, `aud` containing the issued `client_id`, `exp` in the future (60 s leeway), and `nonce` equal to the attempt's. Any failure discards everything.
4. Requires `chatgpt.tokens.use.direct` in the granted `scope`. Without it, the result is `.planUsageNotGranted`, nothing is stored, and ChatGPT stays signed out (no `chatgpt.endReason` is recorded, since no session existed). A `subscription_sharing_user_not_eligible` error on the first model-list call maps to `.planNotEligible`: the stored session is deleted again through `endSession(.planNotEligible)`, so the reason is recorded. The spike showed a Free account gets the scope and a working model list, so a Free account is not refused: `.planNotEligible` only comes from `subscription_sharing_user_not_eligible`, which the spike could not produce. Some accounts are refused on OpenAI's own page with no callback (a workspace account got `3p_login_workspace_scope_denied`): the sheet stays open until the user closes it, which ends the attempt as a cancellation, and the receiver's timeout stops the listener.
5. Stores the tokens, the email, the `client_id` and the `sub` (after the account-change check in "Session storage"). Then it reads the model list, picks a default if none is chosen (the first `visibility == "list"` entry whose slug starts with the newest `gpt-` family, otherwise the first), and publishes `.signedIn`. If the list can't be read (offline, or a 5xx), the session is kept and published as `.signedIn` with no model, so the provider reports `.missingConfiguration` until a later read succeeds.

The model list is read again after each sign-in, once per launch while signed in (started in the background by the first `availability()` call or Settings visit, whichever comes first; `availability()` itself answers from the stored state and never waits for the read), and each time Settings → Providers opens. `refreshModels(rejecting:)` reads it, and if the chosen slug is missing or is the rejected one, selects the default and records the old name for Settings' "no longer available" note. A `subscription_sharing_user_not_eligible` from any model-list read calls `endSession(.planNotEligible)`, so an account kept after a failed first read is still caught.

User cancellation (`ASWebAuthenticationSessionError.canceledLogin`) ends the attempt silently. Discovery or exchange failing with a `URLError` maps to "couldn't reach ChatGPT".

### Renewal

`accessToken()` is actor-isolated, so concurrent callers queue on one in-flight renewal (`Task` stored in the actor and awaited by later callers). It returns the stored token if it expires in more than 5 minutes. Otherwise it renews, but never before `earliest_refresh_at`. A renewal posts `grant_type=refresh_token`, the `client_id`, the `refresh_token` and the `resource` (no `scope`), then stores the new pair before returning. A terminal error code (see Context) deletes the session and throws `.unavailable(.signedOut)`. A `URLError` throws `.network` and keeps the session. A 5xx throws `.unavailable(.serviceUnavailable)`. A `refresh_token_reused` after a crash between "received" and "stored" is accepted as a sign-out: there is no safe recovery.

**A rejected access token.** OpenAI can reject a token the device still thinks is valid (a wrong clock, or a token revoked early). `renewAfterRejection(of: token)` renews only if `token` is still the stored one, so several turns rejected at once share one renewal, and returns the new token. It ignores `earliest_refresh_at`: that only guards against refreshing too often, and a rejected token can't be used anyway. If OpenAI refuses an early refresh, the session ends as below. The provider sends the request again once with it, before emitting any event. If the renewal is refused, or the renewed token is rejected too, the provider calls `endSession(.signedOut)`. `endSession(_:)` deletes the session (as sign-out does, without revocation) and records the reason in `chatgpt.endReason` for Settings. The provider also calls it for `chatpass_v2_*` (`.signedOut`) and `subscription_sharing_user_not_eligible` (`.planNotEligible`).

**Sign-out against a running renewal.** The actor keeps a session generation, bumped by sign-out, `endSession` and a new sign-in. A renewal captures the generation when it starts, and stores its result only if the generation hasn't changed. Otherwise it drops the new pair and throws `.unavailable(.signedOut)`. Sign-out also cancels the in-flight renewal task. The new refresh token that OpenAI may have issued is then never stored, so it can't be used, and it expires on OpenAI's side.

### The Responses API mapping

`ResponsesMapping` builds:

```json
{ "model": "<slug>", "instructions": "<system text>", "store": false, "stream": true,
  "tools": [{"type":"function","name":"…","description":"…","parameters":{…}}],
  "input": [
    {"role":"user","content":[{"type":"input_text","text":"…"}]},
    {"role":"assistant","content":[{"type":"output_text","text":"…"}]},
    {"type":"function_call","call_id":"…","name":"…","arguments":"<JSON string>"},
    {"type":"function_call_output","call_id":"…","output":"…"} ] }
```

- The first system message becomes `instructions`. Any later system message is appended to it. The orchestrator's untrusted-data labels are already in the tool output text.
- An assistant message with text and tool calls becomes its text item followed by one `function_call` item per call, in order. A tool result becomes a `function_call_output`. A failed tool's output text is passed as is: the orchestrator already words it as an error.
- `tools` is omitted when empty. No `tool_choice` or `parallel_tool_calls` (the defaults are fine), and none of the forbidden fields. The default lets the model make several function calls in one response. The parser emits each as its own `.toolCall` in output order, and the orchestrator already collects them all, so the next request carries each `function_call` and its `function_call_output` in that order.
- Reasoning: the request never asks for or sends back reasoning. The spike showed OpenAI accepts `include: ["reasoning.encrypted_content"]`, but a tool-call turn returned no reasoning item to replay, and the tool round trip works without it, so the model simply reasons again after each tool result. Sending reasoning back can be a later change, once a real stream with a reasoning item and a tool call can be recorded.

`ResponsesStreamParser` consumes SSE events:

- `response.output_text.delta` → `.text(delta)`.
- `response.output_item.added` with a `function_call` item → start a call (`call_id`, `name`). `response.function_call_arguments.delta` → append. `response.output_item.done` → parse `arguments` as JSON and emit `.toolCall`. Invalid JSON → `.unknown`.
- `response.output_item.done` with a `reasoning` item → ignored, like any item that isn't a `function_call`. `response.metadata` is ignored too.
- `response.completed` → `.finished(Usage(input_tokens, output_tokens))`.
- `response.failed`, `response.incomplete` and `error` → `ChatGPTErrorMapping` by `error.code`. `incomplete` for any reason other than a limit → `.unknown`.
- Unknown event types are ignored, so new events don't break the stream.

The spike confirms these event names against a real stream, and the recorded fixtures pin them.

### Error mapping

| Signal | Error |
|---|---|
| `subscription_sharing_usage_limit_exceeded` (429, or in `response.failed`) | `.unavailable(.usageLimitReached)` |
| `subscription_sharing_invalid_user`, `token_revoked` (what the API returned for a revoked token), any other 401 | Renew once through `renewAfterRejection(of:)` and send again once. If that's refused or rejected again: `.unavailable(.signedOut)`, after `endSession(.signedOut)` |
| `chatpass_v2_*` | `.unavailable(.signedOut)`, after `endSession(.signedOut)` |
| `subscription_sharing_user_not_eligible` | `.unavailable(.planNotEligible)`, after `endSession(.planNotEligible)` |
| An unknown model (`400`, `error.code = model_not_found`, as the spike recorded) | `.unavailable(.missingConfiguration)`, after the rejected-model callback. The orchestrator turns it into the `.modelNotOffered` stop |
| `subscription_sharing_usage_unavailable`, `subscription_sharing_user_unavailable`, 500, 502, 503, 504 | `.unavailable(.serviceUnavailable)` |
| other 429 | `.rateLimited`. No automatic retry. `Retry-After` is ignored, because `ProviderError.rateLimited` carries no delay and the card's Retry is the user's call |
| 400 with `context_length_exceeded` | `.contextTooLong` |
| `subscription_sharing_unsupported_capability`, `subscription_sharing_route_not_supported`, other 4xx | `.unknown`, logged with `error.code` and `error.param` only, never the body |
| `URLError` network cases | `.network` |
| `CancellationError`, `URLError.cancelled` | `.cancelled` |

`Orchestrator.allowsFallback` becomes `Orchestrator.stopReason(for:)`: `.network`, `.rateLimited` and every `.unavailable(_)` stop the turn. In `fallbackChain` mode, `.network` and `.unavailable(_)` before any output still move to the next candidate as today. `.rateLimited` doesn't move today, and still doesn't: it stops in every mode. `.contextTooLong` (after the existing retry with a larger margin), `.unknown` and `.cancelled` fail or end the turn as they do today.

### Stopping instead of switching

The user decides when a turn moves to another model, unless they picked the switching mode.

**Modes.** `userDefault` ("Only the preferred model") becomes the initial mode: `UserPreferences.routingMode` returns it when the key is unset, `ModelRoutingPolicy`'s default argument becomes it, and it is listed first in `RoutingMode.allCases`, so the Settings picker shows it first. A stored `fallbackChain` or `onDeviceOnly` is kept as is.

**The policy and the offer.** `ModelRoutingPolicy.decide` stays a pure function. It returns the provider to use and an **offer**: the first available, allowed provider of the `fallbackChain` order after the chosen one, in every mode but `onDeviceOnly`, which never offers. When no candidate is available, it returns a stop decision carrying the `RoutingFailure.Issue` list instead of throwing, so the orchestrator ends the turn the same way for both cases.

- **The provider fails** with `.network`, `.rateLimited` or `.unavailable(reason)` → the turn ends with `TurnOutcome.providerStopped(ProviderStop)`. The stop holds the provider, the reason, the offer, and a `TurnCheckpoint` of the history so far (completed tool calls and their results, and any streamed text). No other provider is contacted. In `fallbackChain` mode a `.network` or `.unavailable` failure before output moves to the next candidate once, as today, and emits `providerChanged`, so the answer says which model answered.
- **The chosen model is rejected** (`.unavailable(.missingConfiguration)` from ChatGPT mid-request) → stop with `.modelNotOffered`, with Retry and the usual offer. The account has already selected the default model, so Retry uses it. In `fallbackChain` mode, before any output, it moves to the next candidate like any other `.unavailable` failure.
- **No provider is available at routing time** (for example, Apple Intelligence is off, or the user is signed out of a default ChatGPT) → the same stop, before any request. With no offer, the stop carries every provider's `Issue`, and the card lists each reason with its fix. The turn is saved, so Retry works once something is fixed.
- **Restricted content** (`cloudAllowed = false`) is in the turn or arrives mid-turn while the turn's provider is a cloud provider → in `userDefault` mode, stop with `.dataMustStayOnDevice`, offering the on-device provider. In `fallbackChain` mode, continue on the on-device provider as today, and say so. The restricted content is in the checkpoint, never in a cloud request. When no on-device provider is available, stop with no offer. A conversation already marked to stay on-device never gets this stop (see below).
- **"On-device only" mode** never offers a cloud provider. A stop there has no offer.

**A conversation that stays on-device.** Restricted content never leaves a conversation's history, so without more, every later turn in that conversation would stop with the same card. Instead, when the user answers a `.dataMustStayOnDevice` stop on-device, `TurnRecorder` marks the conversation `staysOnDevice`. In `fallbackChain` mode, the first automatic move on-device for restricted content marks it too. `ModelRoutingPolicy.decide` routes a marked conversation like `onDeviceOnly`, whatever the mode: no warning and no cloud offer, and a stop with no offer when the on-device model is unavailable. `ChatView` shows a one-line note at the top of a marked conversation ("Stays on-device: this conversation has data that can't leave your device"). To use ChatGPT again, the user starts a new conversation. The mark is never cleared, because the restricted content stays in the history. Sending a new message without using the card doesn't mark the conversation: that turn stops again, so staying on-device is always the user's choice.

**Schema.** Saving the stop and the mark needs `IBuddySchemaV2`: `MessageRecord` gains the stop's fields (the reason, the offered provider id and whether it is retired), and `ConversationRecord` gains `staysOnDevice` (false by default), with a lightweight migration stage from V1 in `IBuddyMigrationPlan`. The checkpoint is rebuilt from the saved messages, as a handoff's is.

`TurnRecorder` saves the stop on the assistant message (the reason, the offered provider id and the checkpoint), the same way a handoff checkpoint is saved, so the card survives a relaunch and the turn can still be answered later. `ConversationTurnRunner.resume(_:surface:deadline:confirmations:provider:)` continues a stopped turn from its checkpoint with the given provider: the offered one for **Answer on-device** or **Answer with ChatGPT**, or the same one for **Retry**. Routing is bypassed only for that resumed turn, but `cloudAllowed` is still enforced, so a cloud provider can never be forced onto restricted content. The resumed turn answers under the same user message, and the next new message routes normally (on-device, if the conversation is now marked to stay there). The resumed provider's context budget applies: a ChatGPT-sized history is trimmed for the on-device window as any turn is, and if it still doesn't fit, the turn fails with `.contextTooLong` as today.

**A card's lifetime.** A stop's actions stay live until the user sends another message in that conversation. `TurnRecorder` then marks the stop retired, and the card becomes a note without actions. Answering an old message in the middle of a newer exchange would confuse the history. A resumed turn that stops again replaces the stop on the same assistant message, so there's one card per turn, showing the latest reason and offers.

`ChatModel` turns a `providerStopped` outcome into a `ProviderStopCard` under the partial answer, if any. The card shows a one-line reason, the fix as a secondary action (**Manage usage** for `.usageLimitReached`, **Sign in** for `.signedOut`, **Retry** for `.network`, `.serviceUnavailable`, `.rateLimited`, `.modelNotOffered` and `.modelNotReady`, **Open Settings** (Settings → Providers) for `.missingConfiguration`, and nothing for `.planNotEligible`, `.dataMustStayOnDevice`, `.turnedOffByUser` and `.deviceNotEligible`, whose message already says what to do), and the offer as the primary action. A stop with no offer lists each provider's reason with the same fixes. Per OpenAI's guidelines, **Manage usage** is the primary action for a usage-limit stop, with the offer second. Once the user has opened Manage usage from the card, the card adds **Retry**. **Sign in** runs the same sign-in as Settings from the card, and when it succeeds, `ChatModel` resumes the turn with ChatGPT, since signing in from that card says what the user wants. After a first sign-in with an account, the welcome sheet comes first, and the turn resumes only once the user taps Continue. If the sign-in is cancelled or fails, or the welcome sheet is closed without Continue, the card stays as it was. Once the turn is answered, the card stays as a small note above the answer.

From an intent, `AskIBuddyIntent` turns a stop into its spoken and shown result ("ChatGPT's plan limit is reached. You can finish this in IBuddy."), and the conversation is saved with the stop, so opening IBuddy (through the existing handoff deep link) shows the card. The intent never offers to switch providers itself. This keeps the Siri flow short, and avoids sending data to the cloud from a voice yes or no.

*Alternative considered:* pausing the turn and asking through the confirmation UI ("Answer on-device instead?"). That would keep the turn alive while it waits, block the conversation, and mix model choice with tool confirmations. Ending the turn with a checkpoint reuses the handoff mechanism, which already guarantees tools never run twice.

### Context window and capabilities

The models endpoint reports `context_window` for each model (272,000 for the visible ones, with a larger `max_context_window`), so `RemoteModel` carries `contextWindow`, and `ChatGPTProvider` declares the chosen model's `context_window`, or a conservative 128,000 tokens when the list doesn't give one. It declares tools on (`maxTools` 32), vision off until M4, `knowledgeCutoff = nil` (unknown, since it varies by model and the list doesn't report it), and `isOnDevice = false`. The orchestrator fits requests to that window, and a `context_length_exceeded` from OpenAI still maps cleanly. There is no hard-coded table, because the plan's model list changes without app releases.

### Settings UI

Follows the `ui-component` skill and OpenAI's UI guidelines. Signed out: a **Continue with ChatGPT** button in OpenAI's approved format, with one line saying it uses your ChatGPT plan, and the reason when there is one ("Signed out: sign in again", "Your ChatGPT plan doesn't include IBuddy"). Signed in: the email, a model picker with "Using ChatGPT plan" next to it, **Manage usage**, and **Sign out** (with a confirmation). Declining on OpenAI's page shows "IBuddy wasn't given access", a sign-in without plan usage shows that IBuddy needs permission to use the plan, and a model that disappeared shows a one-line note under the picker.

`ChatGPTWelcomeSheet` appears after the first successful sign-in with an account, and comes back until the user taps **Continue**, which sets `chatgpt.welcomeShown`: each time Settings → Providers opens, and after a sign-in from a stop card. Until then, `ChatGPTProvider` reports `.unavailable(.missingConfiguration)`, so nothing is sent to OpenAI before the user has seen the disclosure. It says three things, one line each: requests count against your ChatGPT plan, your messages and what IBuddy's tools find for them are sent to OpenAI to answer, and Manage usage controls IBuddy's share. The second line is the disclosure Apple's App Review Guideline 5.1.2(i) asks for before personal data goes to a third-party AI, and Continue is the permission. Nothing else in the app repeats it.

The "Preferred model" picker lists ChatGPT only while signed in. If ChatGPT is the default when a session ends without Sign out, it stays listed with "Signed out". The routing picker lists "Only the preferred model" first. All state lives in `ChatGPTSettingsModel` and `ProvidersSettingsModel`. The views hold no logic.

### Evals

`ibuddy-evals --provider chatgpt [--model <slug>]` uses the same `ChatGPTAccount` on macOS with the loopback receiver and the default browser (macOS is the documented open-source case), and macOS Keychain items under `dev.ibuddy.evals`. The scenario `remind-me-to-buy-milk-chatgpt.yaml` reuses the M0 expectations. The CLI isn't shipped.

## Risks / Trade-offs

- [The self-serve path isn't meant for iPhone apps, or OpenAI changes its rules] → The spike fails fast and cheaply. Option B is a documented fallback, and the plumbing is kept for key-based providers either way.
- [Plan usage is a 2026 feature, and event names, error codes or scopes may change] → Error mapping is by code with a safe `.unknown` default, unknown stream events are ignored, endpoints come from discovery, and recorded fixtures make a change visible in one place.
- [The plan's limit is shared with ChatGPT itself and other apps, and a Free plan's limit is much lower, so IBuddy can hit the limit unexpectedly] → The turn stops with a clear reason, Manage usage, and a one-tap on-device answer. No silent retries.
- [Stopping adds a tap whenever the cloud is down or the user is offline, which can feel slower than the old automatic switch] → It was the user's choice, for clarity and privacy. The offer is the card's primary action, so it's one tap. Users who want the old behavior can pick "Preferred, then on-device, then others".
- [Making the stop the initial mode changes M0 behavior, and existing tests encode the switch] → Task 5.2 pins the switch tests to `fallbackChain` and rewrites the rest for the stop, and the spec coverage gate catches any orphaned tag.
- [A user who never opened the routing picker moves from the switch to the stop] → Intended. The picker shows the new mode first, and the old one is a tap away.
- [The welcome sheet's disclosure adds text] → One line, on a sheet already shown once. Leaving it out risks App Review under Guideline 5.1.2(i).
- [The refresh token rotates, and a crash between receiving and storing a new pair loses the session] → The new pair is stored before it is used. The remaining window is tiny, and the worst case is one sign-in.
- [The loopback listener could accept a connection from another app on the device] → It binds to `127.0.0.1` only, on an ephemeral port, and lives only during the attempt (with a timeout). It answers 404 to, and ignores, any request that isn't `GET /auth/callback` with the attempt's `state`, so a stray request can't end the attempt. It stops after the first matching request. A code it receives is useless without the PKCE verifier.
- [Discovery could be tampered with or change hosts] → Its issuer and endpoints are checked against OpenAI's sign-in host before use, so a refresh token or code never goes to a host named only by the document.
- [Sign-out races a renewal and the session comes back] → The session generation check drops a renewal that finishes after sign-out.
- [Disconnecting IBuddy in ChatGPT's settings isn't reported] → The next request or renewal fails, maps to `.signedOut`, and Settings says so.
- [Tokens readable after first unlock are exposed if the device is compromised while it has been unlocked once] → Same class as plugin secrets. `ThisDeviceOnly` keeps them out of backups.
- [A model's `context_window` may be missing from the list, or larger than what is practical to send] → The provider falls back to 128,000 tokens, which only means more trimming. M3 revisits budgets.

## Migration Plan

Nothing ChatGPT-related is stored before this change. A user who never signs in sees a signed-out ChatGPT row in Settings, and, if they never picked a routing mode, the stop card instead of the automatic switch when the on-device model is off. A stored routing mode is kept. The SwiftData store migrates from V1 to V2 on first launch, without losing anything, and every existing conversation starts unmarked. To roll back, revert the change. A build that only knows V1 can't open a V2 store, so a rolled-back build needs the app deleted and installed again (builds only go to TestFlight testers today). The `dev.ibuddy.account.openai.chatgpt` Keychain items and the new preferences keys are ignored by older builds, and Sign out removes the tokens.

## Open Questions

- The copy for the stop cards and the welcome sheet. This can be settled during Try it.
- The "Automatic" label for no preferred model. It means on-device until M3's auto routing makes it automatic, and in "Only the preferred model" it never switches. The docs call `fallbackChain` "the switching mode" to keep the two apart. Whether the label should read "On-device" until M3 can be settled during Try it.
