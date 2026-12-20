# 0021: Lock in with fewer scenarios, the cheapest test, and full audits before a release

- Status: Accepted
- Date: 2026-12-20
- Change: `add-calendar-plugin` (decided while finishing it)

## Context
Locking in `add-calendar-plugin` took far longer than building it. The change had dozens of scenarios, many of them edge cases. Each needed its own tagged test, and the pre-push hook refused the push until all 38 that were left had one. Every test was also run once with the change undone, which roughly doubled the work. Many tests ran on the iOS Simulator, where one run takes minutes and the result depends on machine load. The full-screen accessibility audits failed on system drawing that isn't ours (the keyboard, the title menu), and a single one of those took more than an hour without settling. Gate failures that weren't caused by the change, such as compiler deprecations in the dictation code failing DocC, were found only at the end.

## Decision
- **Fewer scenarios.** A spec's scenarios are the behavior a user can see, about 10–15 per change. Edge cases go in `design.md` and get ordinary, untagged tests where they are worth one.
- **The cheapest test that checks the scenario.** A Mac package test first. Simulator app or UI tests only when the scenario is about the app's own wiring. A scenario only a person can judge (how a screen reads, what the on-device model says) may be listed in `openspec/manual-checks.txt` after the person tried it and said it works; spec coverage accepts it.
- **Shown to fail only where it matters.** Running a test with the change undone is required for security invariants (confirmations, untrusted output, `cloudAllowed`) and tool-call translation. For other tests it is optional.
- **Full-screen accessibility audits run before a release**, with `scripts/gate.sh audits`, not in every change's `app` gate. The UI tests still drive each screen; the audit inside them runs only with `IBUDDY_FULL_AUDITS=1`. Components keep their snapshot and accessibility checks in `ios-kit`.
- **Check coverage before Lock in.** Run `swift scripts/check-spec-coverage.swift --change <id>` when Build ends, so the list of scenarios and where each is tested is known before writing tests.
- **A failure the change didn't cause doesn't block it.** If a gate fails the same way on `main`, note it in `tasks.md` and fix it in its own change. DocC no longer fails on compiler deprecation warnings, which aren't documentation problems.

## Consequences
- Lock in for a change like `add-calendar-plugin` should take well under an hour.
- Fewer scenarios means less is pinned by name; untagged tests still guard edge cases, and the reviewers check that they exist.
- An accessibility regression on a full screen can reach `main` and is caught at the release audit instead. The release skill runs `scripts/gate.sh audits`.
- A hand check isn't repeated automatically. It is only for what a test can't judge.

## Alternatives
- Keep one test per scenario and mutation runs for all of them: the cost that prompted this.
- Drop the full-screen audits: they still find real problems, just not reliably enough to block every change.
