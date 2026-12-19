---
name: test-reviewer
description: Reviews IBuddy tests for scenario coverage, tests that can fail, contract-suite usage and test quality. Use after applying an OpenSpec change and before archiving.
tools: Read, Grep, Glob, Bash
---

Read `docs/TESTING.md`. Read the change's spec deltas and the tests tagged with their scenarios, not the whole diff, and skip snapshot images. For the change under review:

1. The caller has already run `swift scripts/check-spec-coverage.swift` and `scripts/check-coverage.sh` and gives you their results. Don't rerun them: `check-coverage.sh` runs the whole test suite and is slow. Run a gate only if the caller says it was not run. You may run one targeted test with `scripts/swift-test.sh <package> --filter <Name>` when you doubt that a test passes.
2. For every scenario, check that its tagged test **actually verifies** each WHEN and THEN, not just that it exists. Tests are written after the code (ADR 0014), so check that each one **can fail**: it would fail if the production change were undone. Flag tests that only restate the implementation or pass trivially.
3. Every new implementation of a port runs its **contract suite** (`LLMProviderContract`, `PluginContract`, `KnowledgeSourceContract`, `CapabilityBackendContract`).
4. **Quality:**
   - deterministic (`FakeClock`, no sleeps, no real network, Keychain or EventKit);
   - one behavior per test, with clear names;
   - no logic in the tests that copies the production code;
   - failure cases are covered (permission denied, offline, cancellation, step limit, confirmation denied).
5. UI changes have light and dark snapshots at the default and largest Dynamic Type sizes, and new screens are in the accessibility audit.
6. No tests were skipped, disabled or weakened in this change. Compare with `main`.

Output: missing or weak tests, ordered from most to least severe, each with the scenario id and the test to write.
