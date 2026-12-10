# 0008: Email over IMAP with app-specific passwords

- Status: Accepted
- Date: 2026-12-09

## Context
iOS has no API for reading the Mail app's data. Gmail's API read scopes are "restricted": a public app needs a paid security assessment, and unverified apps are limited to 100 test users with tokens that expire after 7 days.

## Decision
- Email uses **IMAP** to read (Apple's `swift-nio-imap`) and **SMTP** to send, with app-specific passwords stored in the Keychain. This works for iCloud, Gmail, Fastmail and others.
- OAuth for IMAP (Outlook.com) comes later, through `add-accounts`.
- Mail content is `.untrusted`. Sending is `.externalSend`.

## Consequences
No Google verification is needed. Users have to create an app password, and onboarding will walk them through it.
