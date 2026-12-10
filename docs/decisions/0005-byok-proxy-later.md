# 0005: Bring your own keys now, self-hostable proxy later

- Status: Accepted
- Date: 2026-12-09

## Context
Cloud models, web search and Google Places need API keys. A hosted backend would hide keys and allow a paid tier, but it adds infrastructure, auth and cost from day one.

## Decision
- v0.x is **bring your own keys (BYOK)**: keys are stored in the Keychain and sent only to the provider they belong to.
- The provider layer is designed so that a **self-hostable proxy** can be added later as just another `LLMProvider` (`add-proxy-provider`, M13).

## Consequences
- No server to run.
- Non-technical users need keys until the proxy exists, or can use on-device and local models (Ollama, LM Studio).
