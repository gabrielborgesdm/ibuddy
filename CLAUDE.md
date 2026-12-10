# CLAUDE.md

Read **[AGENTS.md](AGENTS.md)** first. It is the source of truth for commands, layer rules, the spec-first TDD workflow, and the "never do" list.

Quick reminders for Claude Code:

- Feature work starts with an OpenSpec change (`/openspec-propose`) and is applied with `/openspec-apply-change` **test-first**. Use the `tdd-scenario` skill.
- Run `scripts/swift-test.sh` and `swift scripts/check-architecture.swift` before saying a task is done.
- Use the repo skills (`new-plugin`, `new-provider`, `new-capability-backend`, `ui-component`) instead of hand-scaffolding.
- Before archiving a change, get it reviewed by the `swift-architect`, `security-reviewer` and `test-reviewer` agents.
- Commits follow Conventional Commits. Do not add `Co-authored-by` or "Generated with" attribution lines.
- Run tests through `scripts/swift-test.sh`, which also works when only Command Line Tools are installed.
