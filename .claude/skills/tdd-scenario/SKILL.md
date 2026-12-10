---
name: tdd-scenario
description: Implement OpenSpec scenarios test-first (red → green → refactor) with `.spec(...)`-tagged Swift Testing tests. Use whenever applying an OpenSpec change, fixing a bug, or adding any behavior in IBuddy.
---

# TDD from OpenSpec scenarios

You implement behavior **only** by making a failing, scenario-tagged test pass. Never write production code before its test has been seen failing.

## Inputs
- The active change: `openspec/changes/<id>/` (`proposal.md`, `design.md`, `tasks.md`, `specs/<capability>/spec.md`).
- If there is no change and this is a bug fix, first write a test that reproduces the bug.

## Loop (one scenario at a time)

1. **Pick the next scenario** from the spec deltas, in the order given by `tasks.md`.
2. **Compute its id:** `<capability>/<slug>`, where the capability is the spec folder name and the slug is the title lowercased with each run of non-alphanumeric characters replaced by `-`. (`SpecTrait.slug(fromTitle:)` implements this rule.)
3. **Red.** Write the test in the module's test target:
   ```swift
   @Test(.spec("<capability>/<slug>"))
   func <camelCaseScenarioName>() async throws { … }
   ```
   - Use doubles from `IBuddyTestSupport` (`MockProvider`, `FakeClock`, `InMemoryKeychain`, …). No network, no real Keychain, no EventKit.
   - Each **WHEN** sets up the state or action, and each **THEN** becomes an `#expect`.
   - Run `scripts/swift-test.sh <package> --filter <TestName>` and **confirm it fails for the expected reason**: an assertion failure, not a compile error in unrelated code. If it fails for the wrong reason, fix the test first.
4. **Green.** Write the smallest production change that makes it pass. Run the test again.
5. **Refactor.** Keep the full suite green while you refactor: `scripts/swift-test.sh`. Apply the code standards (AGENTS.md).
6. **Tick** the matching task in `tasks.md`.

## After all scenarios
- `swift scripts/check-spec-coverage.swift --change <id>`: every scenario of the change is covered.
- `swift scripts/check-architecture.swift`, `swiftlint lint --strict`, `swift format lint --recursive --strict .`
- `scripts/check-coverage.sh`: at least 80% on core modules.
- Report which scenarios were covered and which commands you ran, with their results. If something fails, say so and show the output.

## Never
- Write production code without a failing test first.
- Weaken an assertion, skip a test, or delete a test to get green. If a scenario is wrong, change the spec **and** its test together, and say so.
- Tag one test with a scenario it doesn't actually verify.
