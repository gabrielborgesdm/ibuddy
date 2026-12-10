# AGENTS.md: how to work on IBuddy (for humans and AI agents)

This is the single source of truth for working in this repo. `CLAUDE.md` points here. Read it fully before changing code.

## What this is

IBuddy is an iOS 26+ AI assistant written in Swift 6 and SwiftUI. It works with several model providers, has plugins, and can be invoked from the Action Button, Siri and Shortcuts. The architecture is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and the plan is in [docs/ROADMAP.md](docs/ROADMAP.md).

## Commands

```bash
swift build --package-path Packages/IBuddyKit                  # build core modules (macOS host)
scripts/swift-test.sh                                          # IBuddyKit unit + integration tests
scripts/swift-test.sh Packages/IBuddyKit --filter Agent        # one area
scripts/swift-test.sh Packages/IBuddyPlugins                   # plugin tests
swift format lint --recursive --strict .                       # formatting check
swift format --in-place --recursive Packages App               # format
swiftlint lint --strict                                        # lint rules
swift scripts/check-architecture.swift                         # layer/import rules
swift scripts/check-spec-coverage.swift                        # every spec scenario has a tagged test
swift scripts/check-plugin-permissions.swift                   # plugin permissions ↔ Info.plist
scripts/check-coverage.sh                                      # ≥80% on core modules
openspec list && openspec validate --all --strict                    # specs and changes
xcodebuild -project IBuddy.xcodeproj -scheme IBuddy \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test # snapshot + UI tests
```

## Workflow: spec first, then test-driven

1. **No feature code without an OpenSpec change.** Use `/openspec-propose <id>`, or the `openspec/changes/<id>/` folder.
2. **TDD from scenarios.** Every `#### Scenario:` gets a test tagged `@Test(.spec("<capability>/<scenario-slug>"))`. Write it, **watch it fail**, make it pass, then refactor. The `tdd-scenario` skill walks through this.
3. **Bugs start with a failing test** that reproduces them.
4. Before archiving, ask the `swift-architect`, `security-reviewer` and `test-reviewer` agents to review the change.
5. Meet the **Definition of Done** in [CONTRIBUTING.md](CONTRIBUTING.md).

## Layer rules (enforced by SwiftPM and `scripts/check-architecture.swift`)

```
IBuddyCore          ← no IBuddy imports, no Apple service frameworks (Foundation, UniformTypeIdentifiers only)
IBuddyDesignSystem  ← SwiftUI only
IBuddyPluginSDK     ← Core, DesignSystem
IBuddyProviders     ← Core (+ FoundationModels)
IBuddyServices      ← Core, PluginSDK (+ Apple frameworks)
IBuddyAgent         ← Core, PluginSDK, Providers, Services. Never SwiftUI or UIKit
IBuddyUI            ← Agent, PluginSDK, DesignSystem, Services. Never Providers
Plugins/*           ← IBuddyPluginSDK ONLY (+ Apple frameworks)
App                 ← everything; it is the composition root (AppEnvironment)
```

## Never do this

- Add singletons, global mutable state, `URLSession.shared` or `UserDefaults.standard`. Inject dependencies instead.
- Use force unwraps, `try!` or `as!` outside tests.
- Use `print`. Use `os.Logger` with `privacy: .private` for user content.
- Use `@unchecked Sendable` or `nonisolated(unsafe)` without a `// SAFETY:` comment.
- Put business logic or I/O in SwiftUI views. They belong in `@Observable` models and services.
- Let a tool with side effects skip `ConfirmationPresenter`, or mark untrusted output as trusted.
- Send data marked `cloudAllowed = false` to a cloud provider.
- Add a dependency without an ADR (see [docs/decisions/0006-dependency-policy.md](docs/decisions/0006-dependency-policy.md)).
- Skip, disable or delete a failing test to get CI green.
- Commit `Config/Local.xcconfig`, keys or team IDs.

## Skills and agents in this repo

| Skill (`.claude/skills/`) | Use it to |
|---|---|
| `openspec-*` | explore, propose, apply and archive changes |
| `tdd-scenario` | run the red, green, refactor loop for each spec scenario |
| `new-plugin` | scaffold a plugin with its contract tests, card snapshot and catalog entry |
| `new-provider` | scaffold an `LLMProvider` with its contract tests and HTTP fixtures |
| `new-capability-backend` | add a backend to a capability (music, places, …) |
| `ui-component` | add a design-system component that meets the quality bar |
| `release-testflight` | bump the version, archive, upload, and write the changelog |

| Agent (`.claude/agents/`) | Reviews |
|---|---|
| `swift-architect` | layers, dependency injection, concurrency, errors, module boundaries |
| `security-reviewer` | untrusted output, confirmations, data policy, secrets |
| `test-reviewer` | scenario coverage, contract tests, test quality |

## Docs to update when you change things

- Behavior: the spec deltas in your OpenSpec change.
- Public API: DocC comments, and the DocC catalog articles if the concepts changed.
- Architecture or a decision: `docs/ARCHITECTURE.md` and a new ADR in `docs/decisions/`.
- UI: `docs/DESIGN.md` if you add tokens or components.
