---
name: tdd-scenario
description: Lock in an IBuddy change with `.spec(...)`-tagged Swift Testing tests, one per OpenSpec scenario, after the person has tried it on a device and said it works. Use for the Lock in phase of an OpenSpec change or the regression test after a confirmed bug fix. Do not use it before that approval.
---

# Lock in scenarios with tests

IBuddy builds first, lets the person try it, and only then writes tests ([ADR 0014](../../../docs/decisions/0014-try-on-device-before-tests.md)). This skill is the last part.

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
5. **Show it can fail.** Undo the production change it covers, for example with `git stash push -- <production files>` or by commenting out the key line, run the test again, and confirm it fails **for the expected reason**: an assertion failure, not a compile error. Restore the change (`git stash pop`) and confirm it passes again. A test that passes without the change verifies nothing, so fix the test.
6. **Tick** the matching task in `tasks.md`.

Run only targeted tests inside the loop. The full suite runs once, below.

## After all scenarios (one final pass)
- `scripts/swift-test.sh` for each package, and `xcodebuild test` if UI or snapshots changed.
- `swift scripts/check-spec-coverage.swift --change <id>`: every scenario of the change is covered.
- `swift scripts/check-architecture.swift`, `swiftlint lint --strict`, `swift format lint --recursive --strict .`
- `scripts/check-coverage.sh`: at least 80% on core modules.
- Report which scenarios were covered and which commands you ran, with their results. If something fails, say so and show the output.

## Never
- Write the scenario tests before the person has approved the behavior (except for the behavior nobody can check by hand, above).
- Run the full suite or the gates after every scenario.
- Weaken an assertion, skip a test, or delete a test to get green. If a scenario is wrong, change the spec **and** its test together, and say so.
- Tag one test with a scenario it doesn't actually verify, or keep a test you never saw fail.
