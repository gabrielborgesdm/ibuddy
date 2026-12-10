# 0001: Record architecture decisions

- Status: Accepted
- Date: 2026-12-09

## Context
IBuddy is public and spec-driven. Contributors and AI agents need to know **why** things are the way they are, not only what they are.

## Decision
We use MADR-style ADRs in `docs/decisions/`. Any change to module boundaries, dependencies, data model, security model or distribution needs an ADR in the same PR.

## Consequences
Decisions are easy to find and review. Revisiting a decision means adding a new ADR, not quietly editing the old one.
