---
name: tdd-scenario
description: Lock in an IBuddy change with `.spec(...)`-tagged Swift Testing tests, one per OpenSpec scenario at the cheapest level that checks it, after the person has tried it on a device and said it works. Use for the Lock in phase of an OpenSpec change or the regression test after a confirmed bug fix. Do not use it before that approval.
---

# Lock in scenarios with tests

IBuddy builds first, lets the person try it, and only then writes tests ([ADR 0014](../../../docs/decisions/0014-try-on-device-before-tests.md)). This skill is the last part.

**Keep it small and fast** ([ADR 0021](../../../docs/decisions/0021-lighter-lock-in.md)): one short test per scenario, at the cheapest level that checks it, and no extra tests beyond the scenarios unless an edge case in `design.md` needs one. A change this size should lock in in well under an hour. If it is taking longer, stop and tell the person why.

## First: list where each scenario is tested
Run `swift scripts/check-spec-coverage.swift --change <id>` to see the scenarios left. For each, pick one:
- **Mac package test** (seconds): the default, for anything in the packages.
- **App test on the Simulator** (`AppTests`): only for the app's own wiring, such as App Intents and launch arguments.
- **UI test**: only when the scenario is about a screen's flow and nothing cheaper can check it.
- **Checked by hand**: only for what a person has to judge (how a screen reads, what the on-device model says). Add a line to `openspec/manual-checks.txt`: `<capability>/<slug>  <who> on <device>, <YYYY-MM-DD>`, after they said it works.

## Before you start: is it approved?
Only start when the person has tried the change on the Simulator or iPhone and said it works, in this conversation or by ticking the "Try it" task in `tasks.md`. If not:
1. Build and install it (`xcodebuild build` for the app scheme, then install on the Simulator or their iPhone).
2. Give a short list of what to try, one line per scenario: what to do, and what they should see.
3. **Stop and wait.** Don't write tests yet.

The one exception is behavior nobody can check by hand: security invariants (untrusted output, confirmations), `cloudAllowed`, tool-call translation, parsing. Write those tests during Build, using the loop below, and run only them.

## Inputs
- The active change: `openspec/changes/<id>/` (`proposal.md`, `design.md`, `tasks.md`, `specs/<capability>/spec.md`).
- For a bug fix with no change: the fix the person confirmed.

## Loop (one scenario at a time)

1. **Pick the next scenario** from the spec deltas, in the order given by `tasks.md`. If what the person approved differs from the spec, update the spec first and say so.
2. **Compute its id:** `<capability>/<slug>`, where the capability is the spec folder name and the slug is the title lowercased with each run of non-alphanumeric characters replaced by `-`. (`SpecTrait.slug(fromTitle:)` implements this rule.)
3. **Write the test** in the module's test target:
   ```swift
   @Test(.spec("<capability>/<slug>"))
   func <camelCaseScenarioName>() async throws { … }
   ```
   - Use doubles from `IBuddyTestSupport` (`MockProvider`, `FakeClock`, `InMemoryKeychain`, …). No network, no real Keychain, no EventKit.
   - Each **WHEN** sets up the state or action, and each **THEN** becomes an `#expect`.
4. **Pass.** Run only it: `scripts/swift-test.sh <package> --filter <TestName>`.
5. **Show it can fail: only for security invariants** (confirmations, untrusted output, `cloudAllowed`) **and tool-call translation.** Skip this step for other tests. Undo the production change it covers, for example with `git stash push -- <production files>` or by commenting out the key line, run the test again, and confirm it fails **for the expected reason**: an assertion failure, not a compile error. Restore the change (`git stash pop`) and confirm it passes again. A test that passes without the change verifies nothing, so fix the test.
6. **Tick** the matching task in `tasks.md`.

Run only targeted tests inside the loop. The full suite runs once, below.

## After all scenarios (one final pass)
- `scripts/gate.sh --change <id>`. It runs every Definition of Done gate: lint, format, architecture, plugin permissions, `openspec validate`, spec coverage for the change, the package tests with the 80% coverage gate, and DocC, all on the Mac. It skips a gate whose inputs haven't changed since it last passed.
- Report which scenarios were covered and the gate summary. If something fails, say so and show the output.

## Never
- Write the scenario tests before the person has approved the behavior (except for the behavior nobody can check by hand, above).
- Run the full suite or the gates after every scenario.
- Weaken an assertion, skip a test, or delete a test to get green. If a scenario is wrong, change the spec **and** its test together, and say so.
- Tag one test with a scenario it doesn't actually verify, or keep a security test you never saw fail.
- Chase a gate failure the change didn't cause. If it fails the same way on `main`, note it in `tasks.md` and move on.
- Run the iOS Simulator gates for every change. They run before a release (`scripts/gate.sh simulator`), and for a change only when it first adds app or UI tests.
