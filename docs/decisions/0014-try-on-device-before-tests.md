# 0014: Try it on a device before writing the tests

- Status: Accepted
- Date: 2026-12-17
- Supersedes: the "TDD from scenarios" part of [0004](0004-openspec-and-tdd.md)

## Context
[0004](0004-openspec-and-tdd.md) asked for a failing test for every scenario before the code that makes it pass, and the agent workflow added a full test run after every task group. In practice, much of IBuddy's behavior is only judged correctly by trying it: how the chat scrolls above the keyboard, what Siri accepts, how the on-device model answers, how a card looks. During M0 a person often looked at the result on the iPhone and asked for something different, and the tests written up front, and the long suite runs between tasks, had to be thrown away or redone. Time was spent proving behavior nobody had yet agreed was right.

## Decision
- The spec still comes first, and a person still approves the proposal before any code is written.
- A change is applied in two phases, with a person in between:
  1. **Build.** Implement the tasks. While iterating, run only `swift build` and the tests for the code you touched (`scripts/swift-test.sh <package> --filter <Name>`). No full suite and no coverage, lint or spec-coverage gates yet. Then install the build on the Simulator or iPhone and give the person a short list of things to try, taken from the scenarios. **Stop and wait.**
  2. **Lock in.** Only after the person says it works: write the `.spec(...)`-tagged test for every scenario, and show that each one can fail, by running it once against the code with the change undone (stash or comment out the production change) and seeing it fail for the right reason. Then run all the gates once.
- Behavior a person cannot check by hand, such as security invariants, data policy (`cloudAllowed`), tool-call translation and parsing, gets its test during Build, as before, because that test is the only way to see it work. Only targeted runs.
- Bugs: fix it, let the person confirm the fix on the device, then add a regression test that fails without the fix.
- The gates do not change: `scripts/check-spec-coverage.swift` still fails CI for an archived spec or a finished change with an untagged scenario, and the coverage, lint and architecture gates still apply. A change is not done until Lock in has passed.

## Consequences
- The person sees the behavior after one build, not after a whole red, green and refactor cycle.
- Tests describe behavior someone has approved, so fewer of them are rewritten.
- Test-first no longer guarantees that each test can fail. The Lock in step does that instead, and the `test-reviewer` agent checks it.
- `tasks.md` is grouped as Build, a "Try it" checkpoint, then Lock in, instead of alternating red and green tasks.
