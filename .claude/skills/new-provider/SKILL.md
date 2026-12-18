---
name: new-provider
description: Add a new LLMProvider (cloud or local) to IBuddyProviders with capability flags, tool-call translation, recorded HTTP fixtures and LLMProviderContract tests. Use when adding a model provider.
---

# New model provider

1. **OpenSpec change first** (`add-<name>-provider`). Its scenarios cover: streaming text, tool-call round trip, error mapping (401, 429, 5xx, offline), cancellation, the availability states, and a `vision` request if the provider supports it.
2. In `IBuddyProviders/<Name>/` create:
   - `<Name>Provider.swift`, which conforms to `LLMProvider` and declares honest `capabilities` (contextWindow, knowledgeCutoff, tools, vision, nativeWebSearch);
   - the request and response mapping, including translating the shared tool format into the provider's own;
   - streaming parsing (SSE or the provider's format), emitting `.textDelta`, `.toolCall` and `.finished(usage)`.
3. Get the API key from `SecretStore`, which is injected; never read it from the environment. Make all HTTP calls through the injected `HTTPClient`.
4. **Tests** (`tdd-scenario` skill). The provider has no UI of its own, so its request mapping, translation and parsing get tests while you build; the conversation itself is tried in the app before the rest is locked in:
   - `LLMProviderContract.verify(provider)`;
   - recorded fixtures in `Tests/IBuddyProvidersTests/Fixtures/<name>/`, replayed with the `URLProtocol` stub. **No network in tests.**
5. Register the provider in `AppEnvironment`, and add it to the Settings → Providers list.
6. Update the provider table in `docs/ARCHITECTURE.md` and the ROADMAP status.
