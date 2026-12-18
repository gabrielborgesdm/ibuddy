# Proposal: add-chatgpt-sign-in

## Why

IBuddy only runs on Apple's on-device model, which has a small context window, a fixed knowledge cutoff and limited tool use. Most of the roadmap needs a stronger model. The person building IBuddy, like many people, already pays for ChatGPT Plus or Pro, and an API key would mean paying a second time. In 2026 OpenAI started letting open-source apps that run on the user's own device use a Plus or Pro subscription through **Sign in with ChatGPT**. With it, IBuddy can use GPT models with no key and no second bill: the user taps **Continue with ChatGPT** and requests count against their plan.

This change replaces the earlier key-based plan for **M1: Cloud models**. Keys for OpenAI, Anthropic and local servers are deferred (see Out of scope). North star: supports all. The demo phrase *"Remind me to buy milk"* works through ChatGPT from the app and from the Action Button or Siri.

Claude subscriptions can't be used the same way: Anthropic's terms forbid third-party apps from using a Claude subscription login. That is why this change covers ChatGPT only.

## What Changes

- **A spike first.** Before any spec work is built, a spike proves on a real iPhone that IBuddy can sign in through the self-serve open-source path and stream one answer with a tool call against a ChatGPT plan. It also settles how the sign-in returns to the app, and records the outcome in an ADR. If the spike fails, the change stops there.
- **Sign in with ChatGPT** in Settings → Providers: a **Continue with ChatGPT** button opens the system sign-in sheet (OAuth 2.0 with PKCE and OpenID Connect). The first sign-in registers IBuddy as an app on the user's ChatGPT account. A one-time welcome sheet says requests count against the plan and that messages, and what IBuddy's tools find for them, are sent to OpenAI. Nothing goes to OpenAI until the user taps Continue on it. After that, Settings shows the account, "Using ChatGPT plan", a model picker filled from the account's models, **Manage usage** and **Sign out**.
- **A ChatGPT provider** in `IBuddyProviders` that talks to OpenAI's Responses API with the plan's access token. It streams text, translates the shared tool format to function calls and back, reports usage, and maps the plan's errors to typed provider errors.
- **Session handling:** tokens live in the Keychain. The access token, which lasts an hour, is refreshed before it expires, one refresh at a time, because each refresh replaces the refresh token. A token OpenAI rejects early is renewed once before giving up. A session that can't be refreshed, or whose plan no longer qualifies, signs the user out with a clear reason. Signing out revokes the session at OpenAI and deletes everything stored, even if a refresh is still running.
- **No automatic switching between models, unless the user picks it.** "Only the preferred model" becomes the initial routing mode. When the turn's model can't answer (the ChatGPT plan limit is reached, the user is signed out, OpenAI is down, the device is offline, or the on-device model is off), the turn **stops** with a warning that says why and offers the fix (Manage usage, Sign in, Retry or Open Settings) plus the other model (**Answer on-device**, or **Answer with ChatGPT**). Nothing is sent to another model unless the user taps it, and the choice applies to that one turn. Signing in from the warning answers the turn with ChatGPT (after the welcome sheet, on a first sign-in). When there's nothing to offer, the warning lists why each model can't answer, and the turn can still be retried. The same goes for content that must stay on the device: a ChatGPT turn stops before sending it and offers to answer on-device. Once the user answers on-device, the rest of that conversation stays on-device without asking again, and says so. A new conversation uses ChatGPT again. The switching mode ("Preferred, then on-device, then others") stays for users who pick it. From Siri and the Action Button, IBuddy says why it stopped, and the conversation in the app has the buttons. Nothing is ever charged another way.
- **New unavailable reasons:** `UnavailableReason` gets `.signedOut`, `.planNotEligible`, `.usageLimitReached` and `.serviceUnavailable`, each with a message the user can act on.
- **Plumbing:** `SecretStore` and `HTTPClient` move from `IBuddyPluginSDK` to `IBuddyCore`, so providers can use them. Plugins don't notice, because the SDK re-exports Core. `HTTPClient` gains a streaming method with a default implementation.
- An eval option `--provider chatgpt` and a scenario that runs the M0 demo phrase through it.

## Capabilities

### New Capabilities

- `chatgpt-sign-in`: signing in and out with a ChatGPT account, keeping and refreshing the session, choosing a model, and showing plan usage, in the app and for its intents.

### Modified Capabilities

- `providers`: adds the ChatGPT provider (Responses API streaming, several tool calls per answer, tool translation, error mapping, plan-limit handling) and the four new unavailable reasons.
- `model-routing`: "Only the preferred model" becomes the initial mode, in which a turn no longer switches provider on its own. It stops, warns and offers the other provider, and the user can answer the stopped turn with it. A stop with nothing to offer replaces today's failures. Restricted data stops a cloud turn instead of moving it on-device, and once the user answers on-device, that conversation stays on-device. The switching mode keeps switching, for users who pick it.
- `security`: restricted data still never reaches the cloud. ChatGPT tokens stay in the Keychain, go only to OpenAI's sign-in and API hosts (checked even when discovery names others), never appear in logs or URLs, and are revoked and deleted on sign-out, including when a refresh is still running. The sign-in rejects a response it didn't ask for, and ignores stray requests.

## Out of scope

- API-key providers: OpenAI with a key, Anthropic, Ollama, LM Studio and custom servers. The earlier proposals for these were withdrawn, and they can come back as later changes. This change builds the plumbing they would reuse.
- Claude subscriptions: Anthropic's terms forbid it.
- More than one ChatGPT account at a time, and team or enterprise workspace choice beyond what the sign-in sheet offers.
- Images and files in requests. Attachments are M4, and the provider declares no vision until then.
- OpenAI's hosted tools (web search, file search, code interpreter), which plan usage doesn't support anyway, as well as audio and image generation.
- Auto routing between on-device and cloud (M3).
- Showing the model's reasoning, and choosing a reasoning effort.
- A paid or hosted version of IBuddy, which would need OpenAI's commercial partner program.

## Impact

- **IBuddyCore**: `SecretStore` and `HTTPClient` move here, and `HTTPClient.lines(for:)` is added. New: `AccessTokenSource` protocol, four `UnavailableReason` cases. `RoutingMode.userDefault` becomes the initial mode. The PluginSDK surface is unchanged for plugins because Core is re-exported (a minor bump, see design).
- **IBuddyServices**: `ChatGPTAccount` (the sign-in flow, the token exchange, ID-token checks, the serialized refresh, sign-out with revocation, and Keychain storage), `URLSessionHTTPClient.lines(for:)`, the sign-in's callback receiver, and a SwiftData schema V2 (saved stops, and a conversation's "stays on-device" mark) with a migration from V1.
- **IBuddyProviders**: `ChatGPTProvider`, `ResponsesMapping`, `ResponsesStreamParser`, `SSEParser` and the error mapping.
- **IBuddyAgent**: the orchestrator stops instead of switching, except in the switching mode, and `ModelRoutingPolicy` returns the offer. `TurnOutcome.providerStopped` carries the reason and the offered provider. A `TurnRequest` can answer a stopped turn with a given provider, continuing from the saved history without a new user message, and the stop is saved with the conversation. A conversation the user kept on-device for restricted data routes on-device from then on. The existing routing tests are updated.
- **IBuddyUI**: the ChatGPT section of Settings → Providers, the welcome sheet shown after the first sign-in, the model picker, a stop card in the chat with the reason, the fix (Manage usage, Sign in, Retry or Open Settings) and the offered provider, a note at the top of a conversation that stays on-device, and the routing picker with "Only the preferred model" first.
- **App**: `AppEnvironment` builds the account and the provider. `AskIBuddyIntent` says why a turn stopped. Associated Domains or a URL scheme only if the spike needs one.
- **Evals**: the provider option and the scenario.
- **Dependencies**: none new. Sign-in uses `AuthenticationServices`, and ID-token checks use the `Security` framework.
- **Docs**: an ADR for the sign-in flow (from the spike), the provider table in `docs/ARCHITECTURE.md`, `docs/SECURITY_MODEL.md` (tokens, hosts, revocation), and the M1 row in `docs/ROADMAP.md`.
