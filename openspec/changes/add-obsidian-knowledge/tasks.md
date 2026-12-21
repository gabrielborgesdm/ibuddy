# Tasks

Scenario ids below are `knowledge/<slug>` and `obsidian/<slug>`, plus `plugin-sdk/…`, `security/…`, `providers/…`, `context-budget/…`, `model-routing/…`, `chat/…`, `chat-attachments/…` and `design-system/…`. The phases follow [ADR 0014](../../../docs/decisions/0014-try-on-device-before-tests.md) and [ADR 0021](../../../docs/decisions/0021-lighter-lock-in.md):

0. **Spike** (section 0, done).
1. **Build** (section 1). Use only `swift build` and the tests for the code touched. The tests written now cover what nobody can check by hand:
   - ownership and owned-source policy;
   - the tokenizer's parity;
   - parsing;
   - the citation ledger;
   - image preparation;
   - `cloudAllowed`;
   - the ChatGPT request shape for tool images.
2. **Try it** (section 2): on the user's iPhone with their vault. **Stop until the person says it works.**
3. **Lock in** (sections 3 and 4).

Use the `new-plugin` skill for the plugin scaffold, the `ui-component` skill for every UI piece, and design decision 1 for where each type lives.

## 0. Spike (done)

- [x] 0.1 Spike on the user's vault (2026-12-20, `Spikes/ObsidianRAG/`, untracked): embedder, search setup, Core ML, tokenizer, tool images, genericity. Result: EmbeddingGemma 2 int8 Core ML, vector first with keywords at 0.25, cap 1, no reranker, follow-up request for on-device images. Numbers in ADR 0023.
- [x] 0.2 User decisions (2026-12-20): ChatGPT may read the vault by default; the model downloads on first use; build straight from the spike, measuring the iPhone during Try it.

## 1. Build

- [ ] 1.1 Rebase on `add-mail-plugin` once it merges (ADR 0022, SDK 0.6.0). If it hasn't merged when Build starts, build on `main` and rebase before Try it. Verify `git log` shows the mail merge under this branch.
- [ ] 1.2 Write **ADR 0023** (`docs/decisions/0023-retrieval-as-platform-service.md`). It covers:
  - the platform service and ownership;
  - the spike's numbers (no vault content);
  - the EmbeddingGemma 2 weights: Apache 2.0 licence, the notice in acknowledgements, and how to remove them;
  - delivery by Background Assets, with bundling in Debug;
  - why not `NLContextualEmbedding` and why not `sqlite-vec`.

  Mark ADR 0009 superseded, withdraw `sqlite-vec` in ADR 0006, add a note to ADR 0018 about automatic language detection in OCR, and update the ADR index. Verify the index lists 0023 and 0009 says "Superseded by 0023".
- [ ] 1.3 PluginSDK 0.7.0 (design decision 15).
  - The knowledge value types: `KnowledgeSource`, `SourceDocument`, `Block`, `BlockKind`, `Location`, `KnowledgeHit` with its new fields, `SearchRequest`, `SourceStatus`.
  - The `KnowledgeIndex` handle and `FileAccess`, which moves here from Services.
  - `PluginContext.knowledge` and `PluginContext.files`; `ToolOutput.images`.
  - Remove `KnowledgeService` as a `PluginService`.
  - `SemanticVersion.sdk = 0.7.0`, and every plugin's `sdkVersion`.

  Verify `swift build` for both packages and that `check-architecture` passes.
- [ ] 1.4 `SharedOCR` in Services with automatic language detection, used by `PDFTextReader` (design decision 14). Verify the existing extractor tests pass, and that a new fixture test on a scanned Portuguese page keeps its accents.
- [ ] 1.5 `BookmarkFileAccess` in Services: bookmarks per plugin id and coordinated reads. **Test now:** one plugin can't resolve another plugin's bookmark, and a path outside the chosen folder is refused.
- [ ] 1.6 The engine in Services (design decisions 3–4):
  - `KnowledgeEngine` with registration scoped to the owner;
  - chunking from blocks, never splitting tables, lists, tasks, code or callouts;
  - the deterministic header;
  - `KnowledgeStore`: SQLite with the two FTS5 tables, the `LIKE` fallback for short queries, and vectors as BLOBs;
  - brute-force cosine with Accelerate;
  - RRF fusion with keywords at 0.25 and the document-frequency filter;
  - the per-document cap and words-only mode with its reason;
  - file protection on the database directory.

  **Test now:**
  - owner isolation;
  - chunk boundaries;
  - an exact-code query and a query under 3 characters, with a fake embedder;
  - a grep test that the engine names nothing Obsidian-specific;
  - a plain-folder test source running on the engine.
- [ ] 1.7 Tokenizer and embedder (design decision 5).
  - `BPETokenizer`: byte-keyed vocabulary, priority-queue merge, cache.
  - `GemmaEmbedder`: one compile into Application Support, compute units `.all`, the probe self-check with fallback to `.cpuAndGPU` and then words-only, and the card's prompts.
  - `scripts/build-search-model.sh`: uv with pinned versions, conversion with enumerated lengths 128/256/512, int8 weights, output to git-ignored `Config/SearchModel/` with tokenizer files, probe vector and SHA-256 manifest.

  **Test now:** token-id parity against the committed Hugging Face fixture ids for the fixture texts. Verify locally that the script's output embeds the probe at cosine ≥ 0.999.
- [ ] 1.8 `SearchModelAssets` (design decision 6). The bundled backend for Debug, with a build phase that copies `Config/SearchModel/` when present. The Background Assets backend for Release: an asset pack manifest, download after consent, asking before cellular, progress, cancel and resume, and the SHA-256 check. Verify with a fake asset source test, that a missing model means words-only, and that a Debug build with the model loads it.
- [ ] 1.9 `IndexScheduler` (design decision 7):
  - triggers: connect, launch, became active, and Reindex;
  - the `BGProcessingTask` registered in the App, with `Info.plist` `BGTaskSchedulerPermittedIdentifiers` and the `processing` background mode;
  - incremental updates by size, modification date and hash; deletions;
  - an OCR cache by hash;
  - iCloud downloads and counting files still in iCloud;
  - LF and NFC normalization;
  - a protected-data check before opening the database;
  - no embedder in extensions;
  - Siri's 2 s load deadline before falling back to words-only.

  Verify with an engine test that an edited fixture file is re-indexed and a deleted one removed.
- [ ] 1.10 Owned-source policy in the Agent (design decision 2): `EffectivePolicy` takes the owner's sources, and the Orchestrator asks the engine for them. **Test now** (security invariant, shown to fail with the change undone): a vault with `cloudAllowed = false` plus `read_note` on a ChatGPT turn sends nothing and stops with the existing offer to answer on the iPhone.
- [ ] 1.11 Tool images (design decision 10):
  - the Agent prepares `ToolOutput.images` with `ImagePreparer` and counts them in the context budget, replacing images that don't fit with their name and text;
  - ChatGPT sends `function_call_output` as `input_text` and `input_image` items;
  - the on-device provider makes the follow-up request with images in the same session and drops the text the model wrote before it;
  - a provider without vision gets text only, and the turn is never re-routed.

  **Test now:** a recorded ChatGPT request fixture; image preparation strips GPS; budget truncation.
- [ ] 1.12 Note citations (design decision 11):
  - the per-turn citation ledger in the Agent issuing `ibuddy-source://<id>`;
  - `answer.sources` gains a kind and is saved;
  - `IBMarkdownTheme` makes chips only for ids in the ledger;
  - the Sources sheet with Notes above Web.

  **Test now:** an id not in the ledger renders as plain text.
- [ ] 1.13 Obsidian plugin scaffold with the `new-plugin` skill: target `IBuddyPluginObsidian`, manifest (name "Obsidian", summary within 200 characters), catalog entry, and `docs/plugins/obsidian.md`. Verify `swift build` and `check-plugin-permissions`.
- [ ] 1.14 The Obsidian source (design decision 8):
  - the vault check (`.obsidian/` must exist), and reading the vault settings with defaults;
  - the line-based parser: frontmatter subset, headings, paragraphs, lists, tasks, tables, code, callouts, embeds, links and block ids;
  - wikilink resolution;
  - files: PDFs and Office files through the existing extractors, images through their context and OCR;
  - skipping `.obsidian`, `.trash` and dot-folders.

  **Test now:** parser fixtures for each block kind, CRLF and NFD, a malformed frontmatter, and an unresolved link.
- [ ] 1.15 The tools `search_notes` and `read_note` (design decision 9). Both are `read` and untrusted, with vault-relative paths, refusal of paths outside the vault, citation links, and up to 4 images per read. Also the error with an action that opens Sources when no vault is connected, and the status lines. Verify with a plugin contract test, and a test that `..` and symlinks outside the vault are refused.
- [ ] 1.16 Block conversion and cards (design decisions 12 and 13b), with the `ui-component` skill:
  - Obsidian syntax converted to Markdown;
  - `NoteBlockCard` in IBuddyDesignSystem, with caps, "Show whole table" and "Show whole code block";
  - read-only task rows;
  - remote images as links;
  - vault image thumbnails (6, then "Show all N"; Quick Look; VoiceOver label; "Sent to ChatGPT (OpenAI)");
  - previews from the fixture vault.

  Verify the previews render each fixture block and 8 images.
- [ ] 1.17 The Sources screen, the note preview sheet and the chat additions (design decisions 11, 13 and 13a), with the `ui-component` skill:
  - `SourceItem` gains `kind` and a location label (web items unchanged), and `SourceStatusRow`, both in IBuddyDesignSystem;
  - the Sources screen in IBuddyUI with **every state and its exact copy in design decision 13's table**: the download and cellular alerts, the cloud switch on by default with its footer, Reindex and Disconnect with their confirmations;
  - the preview sheet: detents, loading, the cited section with VoiceOver focus, "Open in Obsidian" (`LSApplicationQueriesSchemes`), Quick Look for PDFs at a page, and the no-longer-available and lost-access states;
  - the status lines "Searching your notes…" and "Reading <title>…";
  - the words-only footnote under an answer.

  Verify there is a `#Preview` for every Sources state and every preview-sheet state, using the fixture's 80-character title, its 40-column table and its RTL note.
- [ ] 1.18 Composition in `App/AppEnvironment.swift`: the engine, file access, assets, scheduler, and `PluginContext` with `knowledge` and `files`. Add the EmbeddingGemma 2 licence notice to the acknowledgements. Verify the app builds for the iOS Simulator and launches.
- [ ] 1.19 The fixture vault and evals (design decision 16):
  - the synthetic multilingual vault in test fixtures and in `Evals/fixtures`;
  - eval scenarios: answer from a note, find a note, show a table, a PDF, an image;
  - a retrieval eval that prints recall@5 with the real model.

  Verify `swift run --package-path Evals ibuddy-evals --provider mock` passes.
- [ ] 1.20 Docs:
  - `docs/ARCHITECTURE.md` §3.5 and the lines naming the Knowledge plugin, `NLContextualEmbedding` and `sqlite-vec`;
  - `docs/SECURITY_MODEL.md`: owned-source policy, the index at rest, tool images;
  - `docs/WRITING_A_PLUGIN.md`: `context.knowledge` and `context.files`;
  - the SDK DocC version note;
  - `docs/DESIGN.md`: `SourceItem`, `SourceStatusRow`, `NoteBlockCard`;
  - `docs/ROADMAP.md`: M5, M7 and the search half of M8 in this change; `add-file-access` and `add-knowledge-plugin` folded in.

  Verify DocC builds.

## 2. Try it (stop and wait)

- [ ] 2.1 Build with the model bundled (`scripts/build-search-model.sh`), install on the user's iPhone, connect their vault **Personal**, and give the person this checklist. **Stop until they say it works.**
  - **Connect:**
    - choose the vault; Sources shows indexing with a count, then up to date (`obsidian/vault-connected`, `knowledge/indexing-progress`);
    - choose a folder that isn't a vault (`obsidian/not-a-vault`);
    - ask about notes before connecting (`obsidian/asking-about-notes-with-no-vault-connected`).
  - **Ask, on the device model and on ChatGPT:**
    - "when am I traveling back?" (`obsidian/answer-from-a-note`);
    - "find that note about …" (`obsidian/finding-a-note-by-what-it-s-about`);
    - a question in English about a Portuguese note (`knowledge/question-in-another-language-than-the-note`);
    - an exact booking code or name (`knowledge/exact-code-is-found`);
    - "show me the … table" (`obsidian/show-me-the-table`, `knowledge/table-returned-whole`);
    - a PDF question (`obsidian/answer-from-a-pdf-in-the-vault`);
    - "what does the screenshot in … say?" (`obsidian/looking-at-an-image-in-a-note`, `providers/on-device-model-reads-a-tool-s-image`, `providers/chatgpt-reads-a-tool-s-image`).
  - **Citations:** tap a note chip, open in Obsidian, and check Sources lists Notes above Web (`chat/…`).
  - **Privacy:** turn "Allow ChatGPT" off and ask ChatGPT about notes (`obsidian/vault-kept-on-the-device`).
  - **Freshness:** edit a note in Obsidian on the phone, then ask about the new text (`knowledge/index-stays-current`).
  - **Disconnect,** cancel, then confirm (`knowledge/disconnect-…`). The vault is unchanged in Obsidian (`obsidian/indexing-leaves-the-vault-untouched`).
  - **Measure and note in this task:**
    - the first compile time;
    - later load times;
    - memory during compile (Xcode gauge);
    - full index time;
    - the on-device context window;
    - whether on-device answers with 5 hits fit without truncation.

## 3. Lock in

Write each scenario's `.spec`-tagged test with the `tdd-scenario` skill, at the cheapest level, after 2.1 is approved. Show that each security test fails with the change undone.

- [ ] 3.1 `knowledge/*`: engine tests with the fake embedder for the search, structure, ownership, words-only, status, freshness and disconnect scenarios. Download consent and cellular use a fake asset source. Retrieval quality with the real model stays in the eval (1.19), not in CI.
- [ ] 3.2 `obsidian/*`: plugin tests over the fixture vault for connect, not-a-vault, no-vault, search, find, PDF, table, image, the vault left untouched (hash and modification date of every file before and after), and the cloud setting on and off (security invariant). Card scenarios as snapshots.
- [ ] 3.3 `plugin-sdk/*`, `security/*` (owned-source policy, GPS stripped, index protection), `providers/*` (ChatGPT fixture, on-device follow-up with a fake session, no vision), `context-budget/*`, `model-routing/*`.
- [ ] 3.4 `chat/*` (chip, faked citation, Sources sections) and `chat-attachments/*` (OCR fixture).
- [ ] 3.5 `design-system/*`: snapshots in light and dark × default and `.accessibility3` of `SourceItem` (web, note, file), `NoteBlockCard` (40-column table, 500-line code, tasks, 8 images), **the Sources screen in every state of design decision 13**, with an 80-character vault name, and the preview sheet in each of its states. `performAccessibilityAudit()` on Sources and on the preview sheet. Anything only a person can judge goes in `openspec/manual-checks.txt`, plus the Release download check for the first TestFlight build.

## 4. Definition of Done

- [ ] 4.1 `scripts/gate.sh --change add-obsidian-knowledge` passes: spec coverage, coverage ≥ 80% on core modules, swift-format, SwiftLint, architecture, plugin permissions, DocC. Note any gate that fails the same way on `main` here instead of blocking.
- [ ] 4.2 The docs and ADR from 1.2 and 1.20 are current, `openspec validate --strict` passes, and the UI quality bar is met: Dynamic Type, dark mode, VoiceOver, Reduce Motion and Reduce Transparency.
- [ ] 4.3 Reviews, started in one message with their own slices:
  - `swift-architect` (Swift sources);
  - `security-reviewer` (file access, policy, the index, tool images, providers, citations);
  - `test-reviewer` (specs and tagged tests);
  - `ui-reviewer` (IBuddyDesignSystem, IBuddyUI, the plugin's cards).

  Fold in their blockers and should-fixes.

## Workflow follow-up

- Archive with `/openspec-archive-change` after the reviews, then open the PR.
- Next change: `extend-obsidian-write` (tick tasks, add to notes and the daily note, save chat photos as full-quality originals, diff confirmations).
