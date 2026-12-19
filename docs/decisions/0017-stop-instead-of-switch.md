# 0017: A turn stops and offers another model instead of switching on its own

- Status: Accepted (2026-12-18)
- Date: 2026-12-18
- Change: `add-chatgpt-sign-in`

## Context
In M0 the router fell back to the next provider by itself when the preferred one couldn't answer. With only the on-device model, that rarely mattered. Once ChatGPT is a provider, a silent switch can send a message to the cloud that the user expected to stay on the phone, or answer with a weaker model without saying so. The user has to know which model answers, and choose when that changes.

## Decision
- **Stop and offer by default.** `ModelRoutingPolicy.decide` returns `.serve([providers])` or `.stop(ProviderStop)`. When the preferred provider can't answer, the turn ends with `TurnOutcome.providerStopped(stop, checkpoint)`. The chat shows a `ProviderStopCard` with why it stopped, how to fix it and, when another provider could answer, an offer to use it for this message.
- **`userDefault` is the initial routing mode.** A routing mode the user already stored is kept. Only the opt-in `fallbackChain` mode switches on its own, and it never switches to a cloud provider for restricted content.
- **Restricted data stops.** Content that can't leave the device stops with `.dataMustStayOnDevice`, in every mode, even when the user names a cloud provider.
- **A stop is saved and can be continued.** The stop is stored as a `StoredStop`, which adds SwiftData Schema V2. `TurnRunner.resume(…, provider:)` continues from the checkpoint with the provider the user picked. A stop is retired when it is answered or when the user sends a new message.

## Consequences
- The user always knows which model answered. The price is an extra tap when the preferred model is off.
- Schema V2 migrates V1 without losing data. A build that only knows V1 can't open a V2 store.
- M3's automatic routing must respect the routing mode, and only switch in `fallbackChain`.
