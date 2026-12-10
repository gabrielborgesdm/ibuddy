## OpenSpec change

`openspec/changes/<change-id>/`. Link it here (or "n/a: docs, CI or chore only").

## What & why

<!-- One or two sentences. The details live in the proposal. -->

## Definition of Done

- [ ] `openspec validate --all --strict` passes
- [ ] Every scenario has a `.spec("…")`-tagged test, written **before** the code (`swift scripts/check-spec-coverage.swift --change <id>`)
- [ ] Tests pass, and core coverage is at least 80% (`scripts/check-coverage.sh`)
- [ ] `swift format lint`, `swiftlint --strict` and `swift scripts/check-architecture.swift` are clean
- [ ] Public API has DocC comments
- [ ] `docs/` is updated (ARCHITECTURE, DESIGN, …) and there's an ADR if a decision was made
- [ ] UI: snapshots in light and dark mode at default and largest Dynamic Type, VoiceOver checked (screenshots below)
- [ ] Reviewed with the `swift-architect`, `security-reviewer` (if it touches tools, providers, data or secrets) and `test-reviewer` agents

## Screenshots

<!-- UI changes only: light and dark mode, plus the largest Dynamic Type size. -->
