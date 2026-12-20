# IBuddy

An open-source AI assistant for iPhone that connects to **several model providers** (Apple's on-device model, OpenAI, Anthropic, any OpenAI-compatible endpoint), supports **plugins and connectors**, and is **one tap away** from the Action Button, Control Center, Siri and Shortcuts.

> **Status: pre-alpha.** We're laying the foundation. See [docs/ROADMAP.md](docs/ROADMAP.md) for what's planned and what's done.

## What it will do

- *"Look in my Obsidian notes and tell me when I'm traveling back."*
- *"Add the dentist to my calendar, remind me the day before, and check my email for the confirmation."*
- *"Play that famous song from GTA VI."*
- *"What are the top-rated restaurants near me?"*
- *"What's in this screenshot?"* / *"Compare these three PDFs."*
- *"In my Japan Trip project, what's still left to book?"*

## Principles

- **Private by default.** On-device first. You decide what may reach a cloud model, per plugin and per project.
- **Bring your own keys.** Keys live in the Keychain and never leave the device, except to the provider they belong to.
- **Quick to invoke.** Every capability works from the Action Button, Siri and Shortcuts, not only inside the app.
- **Provider-agnostic and extensible.** Models, plugins, capability backends and knowledge sources are all extension points.
- **Open.** MIT licensed and spec-driven. Contributions are welcome.

## Requirements

- iOS 27 or later, on a device that supports Apple Intelligence (for the on-device model).
- Xcode 26 or later to build.

## Getting started

```bash
git clone <this repo> && cd ibuddy
cp Config/Local.xcconfig.example Config/Local.xcconfig   # then set your DEVELOPMENT_TEAM
brew install swiftlint lefthook openspec
lefthook install
open IBuddy.xcodeproj
```

Run the package tests without Xcode:

```bash
swift test --package-path Packages/IBuddyKit
```

## Documentation

| Doc | What it covers |
|---|---|
| [VISION](docs/VISION.md) | The problem, principles and north-star scenarios |
| [ARCHITECTURE](docs/ARCHITECTURE.md) | Layers, extension points, agent loop, process boundaries |
| [ROADMAP](docs/ROADMAP.md) | Milestones and which capabilities each one unlocks |
| [CODE_STANDARDS](docs/CODE_STANDARDS.md) | Swift conventions, lint and format rules |
| [TESTING](docs/TESTING.md) | TDD workflow, test pyramid, contract tests |
| [DESIGN](docs/DESIGN.md) | The design system and the UI quality bar |
| [SECURITY_MODEL](docs/SECURITY_MODEL.md) | Prompt-injection containment, data policy, secrets |
| [WRITING_A_PLUGIN](docs/WRITING_A_PLUGIN.md) | How to build a plugin |
| [decisions/](docs/decisions/) | Architecture Decision Records |

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md). Every change starts as an [OpenSpec](https://github.com/Fission-AI/OpenSpec) proposal is tried on a device, and is then locked in with a test for each of its scenarios.

## License

[MIT](LICENSE)
