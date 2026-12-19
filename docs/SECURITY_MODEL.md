# Security model

IBuddy reads personal data and lets a language model call tools that change things. The model is **not** a security boundary. The orchestrator is.

## Assets

- API keys, account credentials and the ChatGPT session tokens (Keychain)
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
| A stolen or leaked ChatGPT session | Sign-in is OAuth with PKCE and OIDC checks (state, nonce, issuer, audience, signature against OpenAI's published keys). The redirect comes back through a loopback listener on the device that accepts one request and then closes. Tokens live only in the Keychain (`AfterFirstUnlockThisDeviceOnly`, never synced) under a service name plugins cannot reach. Keychain items outlive a reinstall, so the launch check deletes any session it finds from an earlier install. Requests go only to `auth.openai.com` (sign-in, renewal, revocation) and `api.openai.com` (models and answers), a redirect that would carry a token or a form body to another host is not followed, and send nothing the turn did not need (`store: false`). Tokens never appear in logs, errors, history or traces. Signing out deletes the tokens on the device first, then asks OpenAI to revoke the refresh token, so an offline sign-out still leaves nothing behind. A renewal or sign-in that is still storing tokens when the user signs out deletes them again | Services: `ChatGPTAccount`; Providers: `ChatGPTProvider` (spec `chatgpt-sign-in`) |
| Attached files and images | An attachment is content someone else may have written. Its extracted text reaches the model inside an `untrusted_data` label that names the file, never as instructions, and a message with any attachment counts as untrusted, so every side-effecting tool in the turn confirms. Images are re-encoded before they are stored or sent, with no location, camera or date metadata. Copies live only in the app group, with complete file protection, and are deleted with their conversation (a launch sweep removes strays). Preparing and extracting make no network request. An attachment is sent only to the model serving a turn of its conversation, under the same `cloudAllowed` rule as everything else in the turn. The Office reader refuses zip bombs (50 MB total over every read, 100:1 ratio), stops at 2 M characters while it parses, ignores cells past the last real column, reads each sheet once, never writes entry names to disk and rejects encrypted files. A scanned PDF page is drawn at most 4,096 pixels on its longest side. A file name in a note that stands for an image ("image omitted", "no longer available") is wrapped as untrusted too. The copy a drop makes in the temporary folder is deleted once it is read, and leftovers at launch. The launch sweep deletes nothing when a message's attachment list can't be read. Files are read once at the start of a turn, so a turn that keeps running after the device locks never opens one | Services: `FileAttachmentStore`, `ImagePreparer`, `OOXMLReader`; Agent: `TurnAttachments`, `MessagePolicy` (specs `security`, `chat-attachments`) |
| A cloud model chosen silently | The app never switches to a provider by itself unless the person chose "Preferred, then on-device, then others". A provider that can't serve ends the turn and says why. Restricted data stops with "must stay on-device" and never reaches ChatGPT, even through Siri or after a retry | Agent: `ModelRoutingPolicy`, `TurnRunner.resume` (spec `model-routing`) |
| Runaway loops or cost | Step limit per turn, cancellation, intent deadlines, token usage shown per provider | Agent |

## Rules for contributors

- A new tool must declare its `effect` and `trust` honestly. If in doubt, choose the more restrictive one.
- Never mark output from external content (network, files written by others, email) as `.trusted`.
- New data paths to a cloud provider must respect `cloudAllowed`. Add a test for the "denied" case.
- Ask the `security-reviewer` agent to review any change that touches tools, providers, confirmations, accounts or file access.

Reporting vulnerabilities: see [SECURITY.md](../SECURITY.md).
