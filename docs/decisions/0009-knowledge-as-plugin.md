# 0009: RAG is a general Knowledge plugin

- Status: Superseded by [0023](0023-retrieval-as-platform-service.md)
- Date: 2026-12-09

## Context
Obsidian notes, uploaded files, folders, projects and later email all need retrieval. If RAG were built into the Obsidian plugin, every other source would have to duplicate it.

## Decision
- `IBuddyPluginKnowledge` provides `KnowledgeService`, defined in the SDK.
- Sources conform to `KnowledgeSource` and are attached to a scope: `global`, `project` or `conversation`.
- The plugin owns:
  - chunking;
  - embeddings (on-device `NLContextualEmbedding` by default);
  - SQLite + `sqlite-vec` + FTS5 hybrid search;
  - incremental indexing and citations.
- Obsidian only registers its vault as a source. It falls back to text search if Knowledge is disabled.

## Consequences
One engine to tune and test, a `KnowledgeSourceContract` for every source, and RAG can be turned off or swapped.
