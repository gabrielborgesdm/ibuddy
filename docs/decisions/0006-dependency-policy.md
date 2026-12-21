# 0006: Dependency policy

- Status: Accepted
- Date: 2026-12-09

## Context
Every dependency is code we ship but don't control. In an open-source app that handles personal data, it's also attack surface. UI kits make the app look off-platform and lag behind iOS releases.

## Decision
- **No by default.** A new dependency needs an ADR covering: why first-party APIs aren't enough, maintenance health, license compatibility with MIT, and how we'd remove it.
- **No UI kits.** We use SwiftUI, the HIG, Liquid Glass, and our own `IBuddyDesignSystem`.
- **Approved:**
  - `modelcontextprotocol/swift-sdk` (official MCP client, M12);
  - MarkdownUI (`gonzalezreal/swift-markdown-ui`) or its successor from the same author, to render streamed markdown;
  - a small code highlighter (M1);
  - `pointfreeco/swift-snapshot-testing`, for **tests only**;
  - ~~`sqlite-vec`, for the Knowledge plugin (M5)~~: withdrawn by [0023](0023-retrieval-as-platform-service.md); brute-force search is enough.
- Tools that are not linked into the app (SwiftLint, Lefthook, OpenSpec, XcodeGen for the one-time bootstrap) don't need an ADR.

## Consequences
We sometimes write a little more code ourselves, and the dependency graph stays small, auditable and easy to keep up to date.
