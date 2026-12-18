# 0004: OpenSpec + scenario-driven TDD

- Status: Accepted. The "TDD from scenarios" part is superseded by [0014](0014-try-on-device-before-tests.md).
- Date: 2026-12-09

## Context
The project will grow through many small capabilities, written by humans and AI agents. Behavior needs a single, reviewable source of truth, and every behavior should be proven by a test.

## Decision
- Every change starts as an **OpenSpec** change (proposal, design, tasks and spec deltas). Proposals are reviewed before any code is written.
- **TDD from scenarios:**
  - every `#### Scenario:` gets a failing test, tagged `@Test(.spec("<capability>/<slug>"))`, before the code that makes it pass;
  - `scripts/check-spec-coverage.swift` fails CI when a scenario has no tagged test. This applies to archived specs and to finished changes (all tasks checked). Changes in progress are reported, and `--change <id>` enforces one explicitly in that change's Definition of Done.
- Coverage gate: at least 80% on Core, PluginSDK, Agent and Services. Contract suites run for every implementation of a port.

## Consequences
- Specs and tests can't drift apart unnoticed.
- Each change has a little more up-front work, which pays off in reviewability and safe refactoring.
