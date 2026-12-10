# 0010: Projects are core

- Status: Accepted
- Date: 2026-12-09

## Context
Users want a ChatGPT-style project: a place with instructions, files, folders and conversations, where RAG is scoped to the project.

## Decision
- `Project` is part of the core data model from M0: a seeded "General" project, and `Conversation(projectID)`.
- A project has:
  - instructions;
  - `knowledgeSources`, stored as references and resolved through `KnowledgeService`;
  - defaults: provider or routing policy, enabled plugins, `cloudAllowed`.
- Projects are exposed to Siri and Shortcuts as `ProjectEntity`.

## Consequences
No migration is needed when the project UI ships in M6. Core depends on the Knowledge **protocol**, never on the plugin.
