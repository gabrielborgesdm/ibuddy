# AGENTS.md: how to work on IBuddy (for humans and AI agents)

This is the single source of truth for working in this repo. `CLAUDE.md` points here. Read it fully before changing code.

## What this is

IBuddy is an iOS 27+ AI assistant written in Swift 6 and SwiftUI. It works with several model providers, has plugins, and can be invoked from the Action Button, Siri and Shortcuts. The architecture is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and the plan is in [docs/ROADMAP.md](docs/ROADMAP.md).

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
swift scripts/check-spec-coverage.swift [--change <id>]       # every scenario has a tagged test
swift scripts/check-plugin-permissions.swift                   # plugin permissions ↔ Info.plist
scripts/check-coverage.sh                                      # ≥80% on core modules
scripts/gate.sh [--change <id>] [gate ...]                     # every Definition of Done gate, skipping unchanged ones
openspec list && openspec validate --all --strict                    # specs and changes
xcodebuild -project IBuddy.xcodeproj -scheme IBuddy \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3' test # snapshot + UI tests
```

## Workflow: spec first, try it, then lock it in with tests

The person working with you validates behavior on a device **before** tests are written. Don't spend time on tests or full test runs for behavior nobody has seen yet. See [ADR 0014](docs/decisions/0014-try-on-device-before-tests.md).

1. **No feature code without an OpenSpec change.** Use `/openspec-propose <id>`, or the `openspec/changes/<id>/` folder. After proposing, **stop**. Applying starts only when the person asks for it.
2. **Build.** Implement the tasks. While iterating, run only `swift build` and the existing tests for the code you touched (`scripts/swift-test.sh <package> --filter <Name>`). Don't run the full suite, coverage, lint or spec coverage, and don't write the scenario tests yet. The exception is behavior nobody can check by hand (security invariants, `cloudAllowed`, tool-call translation, parsing): write its test now, and run only that test.
3. **Try it. Stop and wait.** Build and install on the Simulator or iPhone, and give the person a short list of things to try, taken from the scenarios. Don't start step 4 until they say it works. If they ask for changes, go back to step 2 and update the spec if the behavior changed.
4. **Lock in.** Give every `#### Scenario:` a test tagged `@Test(.spec("<capability>/<scenario-slug>"))`, at the cheapest level that checks it (a Mac package test first; the Simulator only for the app's own wiring). A scenario only a person can judge may go in `openspec/manual-checks.txt` instead, once they said it works. **Show a test can fail** (run it with the production change undone) for security invariants and tool-call translation; for the rest it's optional. Keep it small: no extra tests beyond the scenarios unless an edge case in `design.md` needs one. See [ADR 0021](docs/decisions/0021-lighter-lock-in.md) and the `tdd-scenario` skill.
5. **Final gates, once.** Run `scripts/gate.sh --change <id>` (it runs on the Mac only: the iOS Simulator gates run before a release with `scripts/gate.sh simulator`, and when a change first adds app or UI tests). A gate that fails the same way on `main` doesn't block the change: note it in `tasks.md` and fix it separately. The gate script which runs the full suite and the checks in the Definition of Done in [CONTRIBUTING.md](CONTRIBUTING.md). It skips any gate whose inputs haven't changed since it last passed, so after a review fix, run it again and only the affected gates run. Then ask the `swift-architect`, `security-reviewer` and `test-reviewer` agents, plus `ui-reviewer` when the change has UI, to review the change before archiving, following [Running the review agents](#running-the-review-agents).

**Bugs:** fix the bug, let the person confirm the fix on the device, then add a regression test that fails without the fix.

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
| `tdd-scenario` | lock in an approved change with a `.spec`-tagged test for each scenario |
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
| `ui-reviewer` | HIG and Liquid Glass fit, design-system tokens, the UI quality bar, missing states. Also reviews a proposal's UI before Build |

### Running the review agents

A review should take minutes, not an hour. Keep it cheap:

- **Start them all in one message** so they run in parallel.
- **Don't make them rerun the gates.** You already ran `scripts/gate.sh` in step 5. Put its summary (pass or fail for each gate, and the coverage percentage) in the prompt. The agents rerun a gate only if you say it was not run.
- **Give each agent its own slice.** Name the files or directories it should read. `security-reviewer` gets only code that touches accounts, tokens, networking, providers, confirmations or file access. `test-reviewer` gets the change's specs and their tagged tests. `swift-architect` gets the Swift sources. `ui-reviewer` gets `IBuddyDesignSystem`, `IBuddyUI` and `App/Screens`.
- **Leave out generated and bulk files** (snapshots, `*.xcstrings`, lockfiles) with `git diff main...HEAD -- . ':(exclude)*.png' ':(exclude)*.xcstrings'`.
- **For a large change, review in slices** while applying (for example after the provider, then after the settings UI), so no single review reads thousands of lines.
- **Ask for blockers and should-fix only.** Nits are left out of the final pass.

## Docs to update when you change things

- Behavior: the spec deltas in your OpenSpec change.
- Public API: DocC comments, and the DocC catalog articles if the concepts changed.
- Architecture or a decision: `docs/ARCHITECTURE.md` and a new ADR in `docs/decisions/`.
- UI: `docs/DESIGN.md` if you add tokens or components.
