# Security Policy

IBuddy handles API keys, personal data (calendar, reminders, notes, email, location) and model output that may contain prompt-injection attempts. We take reports seriously.

## Reporting a vulnerability

**Please do not open a public issue.** Use GitHub's [private vulnerability reporting](../../security/advisories/new) on this repository.

Please include:
- what's affected (module, plugin, or provider);
- steps to reproduce, or a proof of concept;
- the impact, such as data exposure, an action that bypasses confirmation, or a leaked secret.

We aim to acknowledge reports within 72 hours and to share a fix timeline within 7 days.

## In scope

- An action that skips its confirmation (`.write`, `.externalSend` or `.destructive` tools).
- Untrusted content (email, web, notes) that causes actions without the user's approval. This is prompt injection.
- Data marked `cloudAllowed = false` reaching a cloud provider.
- Secrets that leave the Keychain, show up in logs, or reach the wrong provider.
- Escaping the security-scoped file access the user granted.

The full threat model is in [docs/SECURITY_MODEL.md](docs/SECURITY_MODEL.md).

## Supported versions

Pre-1.0: only the latest TestFlight build and `main` are supported.
