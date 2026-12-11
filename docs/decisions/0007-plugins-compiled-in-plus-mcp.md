# 0007: Plugins are compiled-in native plugins plus remote MCP

- Status: Accepted
- Date: 2026-12-09

## Context
App Store rule 2.5.2 forbids downloading executable code. Users still want to extend the assistant, including with plugins they write themselves (for example, Obsidian).

## Decision
- **Native plugins** are Swift targets in `Packages/IBuddyPlugins`. Each imports **only** `IBuddyPluginSDK`, and they are registered in `App/AppEnvironment.swift` (`makeCatalog`).
- **Remote plugins** are MCP servers (Streamable HTTP + OAuth), wrapped by an `MCPPlugin` adapter. Their tools default to `.untrusted` with a `.write` effect.
- A **Shortcuts bridge** comes later.
- Plugins can provide services to other plugins (`provides` and `requires`, resolved with `context.service(_:)`).

## Consequences
- New native plugins need an app release. Remote plugins don't.
- The SDK is a versioned public surface (semver, `sdkVersion` in the manifest).
