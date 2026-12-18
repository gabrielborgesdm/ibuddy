# Security model

IBuddy reads personal data and lets a language model call tools that change things. The model is **not** a security boundary. The orchestrator is.

## Assets

- API keys and account credentials (Keychain)
- Personal data: reminders, calendar, notes, files, email, location, conversation history
- The user's ability to act: creating, sending and deleting things in their name

## Threats and mitigations

| Threat | Mitigation | Where |
|---|---|---|
| **Prompt injection** through email, web pages, shared notes or MCP results | Tools declare `trust`. `.untrusted` output is wrapped and labeled as data in the prompt. Once untrusted content enters a turn, **every** side-effecting tool (`.write`, `.externalSend`, `.destructive`) requires confirmation for the rest of the turn, even if it was always-allowed. `.externalSend` and `.destructive` tools can never be always-allowed | Agent: `ConfirmationPresenter` (spec `confirmations`, `security`) |
| Actions without consent | Every tool with an effect of `.write`, `.externalSend` or `.destructive` goes through `ConfirmationPresenter`: a sheet in the app, `requestConfirmation` in intents | Agent |
| Private data reaching the cloud | `cloudAllowed` can be set on a plugin, project, knowledge source or tool result. **The strictest one wins.** The router is forced to use on-device, or refuses | Agent: `ModelRoutingPolicy` |
| Leaked secrets | Secrets live only in the Keychain access group, in a namespace per plugin. `HTTPClient` redacts auth headers. Secrets are never logged. No telemetry | Services |
| A plugin overreaching | Plugins import only the SDK (enforced). Each gets its own storage and Keychain namespace. Permissions are declared in the manifest, asked for lazily, and checked against `Info.plist` in CI | SDK, Services, scripts |
| File access escaping its scope | Access is limited to security-scoped bookmarks the user picked, with `NSFileCoordinator` for writes. No paths outside the grant | Services: `FileAccess` |
| A malicious MCP server | MCP tools default to `.untrusted` with a `.write` effect. Each server is added and authorized explicitly. OAuth tokens are stored per server | `remote-plugins` |
| Speech leaving the device | Dictation runs only on-device (`SpeechAnalyzer` with installed assets, never server recognition). Audio and the transcript stay in memory until they become draft text, and nothing is sent or saved before the person sends. `scripts/check-architecture.swift` fails if the dictation folders use file writing, recording or networking APIs. Dictation has its own permission broker, so no plugin can ask for the microphone. Leaving the chat stops the microphone | Services: `SpeechAnalyzerDictationService`; UI: `DictationModel` (spec `dictation`) |
| Runaway loops or cost | Step limit per turn, cancellation, intent deadlines, token usage shown per provider | Agent |

## Rules for contributors

- A new tool must declare its `effect` and `trust` honestly. If in doubt, choose the more restrictive one.
- Never mark output from external content (network, files written by others, email) as `.trusted`.
- New data paths to a cloud provider must respect `cloudAllowed`. Add a test for the "denied" case.
- Ask the `security-reviewer` agent to review any change that touches tools, providers, confirmations, accounts or file access.

Reporting vulnerabilities: see [SECURITY.md](../SECURITY.md).
