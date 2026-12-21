# Contributing to IBuddy

Thanks for helping. This project is **spec-driven**: every change starts as an OpenSpec proposal, is tried on a device, and is then locked in with a test for every scenario in that proposal ([ADR 0014](docs/decisions/0014-try-on-device-before-tests.md)).

## One-time setup

1. Install Xcode 26 or later, then run `brew install swiftlint lefthook openspec`.
2. Run `cp Config/Local.xcconfig.example Config/Local.xcconfig` and set `DEVELOPMENT_TEAM` and `BUNDLE_ID_PREFIX`. This file is gitignored, so never commit your team ID.
3. Run `lefthook install`. This installs hooks that format, lint and check architecture on every commit, and check spec coverage on every push. The unit tests run in CI on every pull request.

## The workflow

```
explore → propose → review → build → try it on a device → lock in with tests → review agents → archive → PR
```

1. **Explore (optional).** Run `/openspec-explore` to think through an idea before there is a plan.
2. **Propose.** Run `/openspec-propose <change-id>`, or write `openspec/changes/<change-id>/` by hand. The change contains `proposal.md`, `design.md`, `tasks.md` and spec deltas, written as `### Requirement:` and `#### Scenario:` with **WHEN** and **THEN**. Then run `openspec validate --all --strict`.
3. **Get the proposal reviewed** before writing code. Open a draft PR with only the proposal.
4. **Build.** Implement the tasks. While iterating, run `swift build` and only the tests for the code you touched. Behavior nobody can check by hand (security invariants, `cloudAllowed`, translation, parsing) gets its test now.
5. **Try it** on the Simulator or iPhone, scenario by scenario. If it's not right, go back to Build, and update the spec if the behavior changed.
6. **Lock in.** Once it works, write a test tagged `@Test(.spec("<capability>/<scenario-slug>"))` for each scenario, at the cheapest level that checks it, and see the security ones fail with the production change undone ([ADR 0021](docs/decisions/0021-lighter-lock-in.md)). Then run the full suite and the Definition of Done checks once. See [docs/TESTING.md](docs/TESTING.md).
7. **Self-review.** Ask the `swift-architect`, `security-reviewer` and `test-reviewer` agents to review the change, or go through their checklists by hand.
8. **Archive.** Run `/openspec-archive-change <change-id>`. This merges the deltas into `openspec/specs/`.

## Definition of Done

Run `scripts/gate.sh --change <id>`. It runs every check below that can be automated on the Mac, and skips any check whose inputs haven't changed since it last passed, so after a small fix only the affected checks run again. Add `--force` to run them all. The iOS Simulator checks (iOS snapshots, app and UI tests, full-screen accessibility audits) run with `scripts/gate.sh simulator` before a release, and when a change first adds app or UI tests ([ADR 0021](docs/decisions/0021-lighter-lock-in.md)).

- [ ] Spec deltas are written and `openspec validate --all --strict` passes
- [ ] Every scenario has a tagged test or a line in `openspec/manual-checks.txt`, and `swift scripts/check-spec-coverage.swift --change <id>` passes
- [ ] Tests pass and core-module coverage is at least 80%
- [ ] `swift format lint`, `swiftlint --strict` and `swift scripts/check-architecture.swift` are clean
- [ ] Public API has DocC comments, and the DocC build has no warnings
- [ ] `docs/` is updated if behavior or architecture changed, and there is an ADR in `docs/decisions/` if a decision was made
- [ ] UI changes meet the quality bar in [docs/DESIGN.md](docs/DESIGN.md): snapshots, Dynamic Type, dark mode, VoiceOver

## Commits and PRs

- Use [Conventional Commits](https://www.conventionalcommits.org/), for example `feat(agent): add step limit` or `fix(reminders): handle denied permission`.
- Keep PRs small, with one OpenSpec change per PR when you can. PRs are squash-merged.
- Fill in the PR template: the change id, tests and screenshots for UI changes.

## Adding a dependency

Dependencies need an ADR. See [docs/decisions/0006-dependency-policy.md](docs/decisions/0006-dependency-policy.md). The default answer is no.

## Code of conduct

By participating you agree to the [Code of Conduct](CODE_OF_CONDUCT.md).
