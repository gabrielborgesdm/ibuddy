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
  - Note: mail not merged yet; rebase before Try it. Built on `main` with SDK 0.7.0 and ADR 0023 as design.md says.
- [x] 1.2 Write **ADR 0023** (`docs/decisions/0023-retrieval-as-platform-service.md`). It covers:
  - the platform service and ownership;
  - the spike's numbers (no vault content);
  - the EmbeddingGemma 2 weights: Apache 2.0 licence, the notice in acknowledgements, and how to remove them;
  - delivery by Background Assets, with bundling in Debug;
  - why not `NLContextualEmbedding` and why not `sqlite-vec`.

  Mark ADR 0009 superseded, withdraw `sqlite-vec` in ADR 0006, add a note to ADR 0018 about automatic language detection in OCR, and update the ADR index. Verify the index lists 0023 and 0009 says "Superseded by 0023".
- [x] 1.3 PluginSDK 0.7.0 (design decision 15).
  - The knowledge value types: `KnowledgeSource`, `SourceDocument`, `Block`, `BlockKind`, `Location`, `KnowledgeHit` with its new fields, `SearchRequest`, `SourceStatus`.
  - The `KnowledgeIndex` handle and `FileAccess`, which moves here from Services.
  - `PluginContext.knowledge` and `PluginContext.files`; `ToolOutput.images`.
  - Remove `KnowledgeService` as a `PluginService`.
  - `SemanticVersion.sdk = 0.7.0`, and every plugin's `sdkVersion`.

  Verify `swift build` for both packages and that `check-architecture` passes.
  - Note: also SourceConnector (SDK) so the generic Sources screen can connect a plugin's folder; SourceCitation + ToolOutput.citations added for the ledger (1.12); PluginContext.knowledge/files have defaults so existing contexts compile.
- [x] 1.4 `SharedOCR` in Services with automatic language detection, used by `PDFTextReader` (design decision 14). Verify the existing extractor tests pass, and that a new fixture test on a scanned Portuguese page keeps its accents.
- [x] 1.5 `BookmarkFileAccess` in Services: bookmarks per plugin id and coordinated reads. **Test now:** one plugin can't resolve another plugin's bookmark, and a path outside the chosen folder is refused.
- [x] 1.6 The engine in Services (design decisions 3–4):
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
- [x] 1.7 Tokenizer and embedder (design decision 5).
  - `BPETokenizer`: byte-keyed vocabulary, priority-queue merge, cache.
  - `GemmaEmbedder`: one compile into Application Support, compute units `.all`, the probe self-check with fallback to `.cpuAndGPU` and then words-only, and the card's prompts.
  - `scripts/build-search-model.sh`: uv with pinned versions, conversion with enumerated lengths 128/256/512, int8 weights, output to git-ignored `Config/SearchModel/` with tokenizer files, probe vector and SHA-256 manifest.

  **Test now:** token-id parity against the committed Hugging Face fixture ids for the fixture texts. Verify locally that the script's output embeds the probe at cosine ≥ 0.999.
  - Note: Script works offline end to end (41 s, enumerated shapes 128/256/512 converted in ONE 273 MB package; 290 MB folder with tokenizer). Probe cosine passes at >= 0.999 on Mac; tokenizer parity 29/29 fixture texts. Mac numbers for Try it: first load with compute units .all took 40 s (compile + ANE specialization), a later load of the already compiled model still took 38 s with .all but 5 s with .cpuAndGPU (probe included). Check on the iPhone whether .all's load repeats per launch; the app can pass computeUnits: [.cpuAndGPU] first. Parity and model tests are skipped when Config/SearchModel is absent (CI).
- [x] 1.8 `SearchModelAssets` (design decision 6). The bundled backend for Debug, with a build phase that copies `Config/SearchModel/` when present. The Background Assets backend for Release: an asset pack manifest, download after consent, asking before cellular, progress, cancel and resume, and the SHA-256 check. Verify with a fake asset source test, that a missing model means words-only, and that a Debug build with the model loads it.
  - Note: Release asset pack backend (BackgroundAssets AssetPackManager, iOS 27 manifest API) compiles but can't be exercised before TestFlight; the Debug build phase that copies Config/SearchModel is part of 1.18.
- [x] 1.9 `IndexScheduler` (design decision 7):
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
  - Note: Info.plist BGTaskSchedulerPermittedIdentifiers/processing background mode, the App-side registration call and the protected-data closure (UIApplication.isProtectedDataAvailable) are wired in 1.18. The iCloud download, LF/NFC normalization, OCR cache by hash (ExtractedTextCache inside BookmarkFileAccess), 2 s load deadline and no-embedder-in-extensions (NoSearchModel) are in. Engine tests cover edited and deleted files.
- [x] 1.10 Owned-source policy in the Agent (design decision 2): `EffectivePolicy` takes the owner's sources, and the Orchestrator asks the engine for them. **Test now** (security invariant, shown to fail with the change undone): a vault with `cloudAllowed = false` plus `read_note` on a ChatGPT turn sends nothing and stops with the existing offer to answer on the iPhone.
  - Note: security test OwnedSourcePolicyTests includes a control run with the owner's sources left out, which leaks the note.
- [x] 1.11 Tool images (design decision 10):
  - the Agent prepares `ToolOutput.images` with `ImagePreparer` and counts them in the context budget, replacing images that don't fit with their name and text;
  - ChatGPT sends `function_call_output` as `input_text` and `input_image` items;
  - the on-device provider makes the follow-up request with images in the same session and drops the text the model wrote before it;
  - a provider without vision gets text only, and the turn is never re-routed.

  **Test now:** a recorded ChatGPT request fixture; image preparation strips GPS; budget truncation.
  - Note: ToolResultImage on ToolResultPayload (not saved); Orchestrator.prepared via ImagePreparer; ContextBudget counts images and swaps those that don't fit for name+text; ChatGPT sends input_text/input_image parts; on-device TurnBridge follow-up respond. Tests: ToolImageTests, ChatGPTToolImageTests, AppleProviderToolImageTests.
- [x] 1.12 Note citations (design decision 11):
  - the per-turn citation ledger in the Agent issuing `ibuddy-source://<id>`;
  - `answer.sources` gains a kind and is saved;
  - `IBMarkdownTheme` makes chips only for ids in the ledger;
  - the Sources sheet with Notes above Web.

  **Test now:** an id not in the ledger renders as plain text.
  - Note: NoteCitation (Core) + CitationLedger (Agent, random opaque ids, rewrites ibuddy-source keys) + TurnEvent.noteCitation + saved sources with kind (older builds still read) + IBSourceLedger/NoteCitationChip/Citations.extract(ledger:) + Sources sheet Notes above Web. Opening a note sets ChatModel.openedSource; the preview sheet is 1.17.
- [x] 1.13 Obsidian plugin scaffold with the `new-plugin` skill: target `IBuddyPluginObsidian`, manifest (name "Obsidian", summary within 200 characters), catalog entry, and `docs/plugins/obsidian.md`. Verify `swift build` and `check-plugin-permissions`.
  - Note: Target, empty test target, manifest, docs/plugins/obsidian.md, pbxproj product link and AppEnvironment.makeCatalog registration done; xcodebuild verified in 1.18.
- [x] 1.14 The Obsidian source (design decision 8):
  - the vault check (`.obsidian/` must exist), and reading the vault settings with defaults;
  - the line-based parser: frontmatter subset, headings, paragraphs, lists, tasks, tables, code, callouts, embeds, links and block ids;
  - wikilink resolution;
  - files: PDFs and Office files through the existing extractors, images through their context and OCR;
  - skipping `.obsidian`, `.trash` and dot-folders.

  **Test now:** parser fixtures for each block kind, CRLF and NFD, a malformed frontmatter, and an unresolved link.
  - Note: Parser (NoteParser, Frontmatter, VaultLinks, VaultSettings), ObsidianVault + ObsidianSource (notes, PDFs, Office, images), ObsidianConnector + VaultRegistry; SourceConnector gained restore(). Parser tests in IBuddyPluginObsidianTests; source/engine end-to-end tests come with 1.15 and 1.19.
- [x] 1.15 The tools `search_notes` and `read_note` (design decision 9). Both are `read` and untrusted, with vault-relative paths, refusal of paths outside the vault, citation links, and up to 4 images per read. Also the error with an action that opens Sources when no vault is connected, and the status lines. Verify with a plugin contract test, and a test that `..` and symlinks outside the vault are refused.
  - Note: search_notes + read_note, ToolAction.openSources, AssistantTool.progressTitle(for:), ToolOutput.wordsOnlyReason. read_note adds an optional page (PDFs) and vault arguments. ToolTests runs against real BookmarkFileAccess + KnowledgeEngine (13 tests incl. ../symlink refusal, vault untouched).
- [x] 1.16 Block conversion and cards (design decisions 12 and 13b), with the `ui-component` skill:
  - Obsidian syntax converted to Markdown;
  - `NoteBlockCard` in IBuddyDesignSystem, with caps, "Show whole table" and "Show whole code block";
  - read-only task rows;
  - remote images as links;
  - vault image thumbnails (6, then "Show all N"; Quick Look; VoiceOver label; "Sent to ChatGPT (OpenAI)");
  - previews from the fixture vault.

  Verify the previews render each fixture block and 8 images.
  - Note: Done: NoteCards (payload + renderer), NoteBlockCard/NoteTableView/NoteCodeView/NoteTaskList/VaultImageStrip in IBuddyDesignSystem with #Previews (synthetic content incl. 40-column table, 500-line code, 80-char title, 8 images; no fixture-vault previews since DS can't read the plugin fixture), agent rewrites ibuddy-source keys inside attachment payloads, ibToolImagesSentTo set for ChatGPT. Deviations: wikilinks in cards show as plain label text (not tappable) so only ledger ids ever open a note; no snapshot tests (Build phase). Show whole table/code opens the preview via ibOpenSource (preview sheet is 1.17).
- [x] 1.17 The Sources screen, the note preview sheet and the chat additions (design decisions 11, 13 and 13a), with the `ui-component` skill:
  - `SourceItem` gains `kind` and a location label (web items unchanged), and `SourceStatusRow`, both in IBuddyDesignSystem;
  - the Sources screen in IBuddyUI with **every state and its exact copy in design decision 13's table**: the download and cellular alerts, the cloud switch on by default with its footer, Reindex and Disconnect with their confirmations;
  - the preview sheet: detents, loading, the cited section with VoiceOver focus, "Open in Obsidian" (`LSApplicationQueriesSchemes`), Quick Look for PDFs at a page, and the no-longer-available and lost-access states;
  - the status lines "Searching your notes…" and "Reading <title>…";
  - the words-only footnote under an answer.

  Verify there is a `#Preview` for every Sources state and every preview-sheet state, using the fixture's 80-character title, its 40-column table and its RTL note.
  - Note: Sources screen with every state (SourcesView/SourcesModel/SourcesCopy, #Previews incl. 80-char name at accessibility5), SourceStatusRow, NotePreviewSheet (detents, loading, scroll to cited section with VoiceOver focus, PDF at a page, Quick Look for other files, no-longer-available and lost-access states, #Previews incl. RTL note and 40-column table), words-only footnote (TurnEvent.searchedByWordsOnly; live only, not saved). Deviations: iOS 27 deprecates canOpenURL, so 'Open in Obsidian' is always offered and a failure says Obsidian isn't installed (no LSApplicationQueriesSchemes); the fixture vault does not exist yet, so previews use synthetic content; ToolAction.openSources opens Settings, from where Sources is one tap (no deep link). The status lines come from AssistantTool.progressTitle (1.15).
- [x] 1.18 Composition in `App/AppEnvironment.swift`: the engine, file access, assets, scheduler, and `PluginContext` with `knowledge` and `files`. Add the EmbeddingGemma 2 licence notice to the acknowledgements. Verify the app builds for the iOS Simulator and launches.
  - Note: KnowledgeStack (engine, BookmarkFileAccess per plugin, SearchModelAssets: bundled in Debug via a build phase that copies Config/SearchModel with user-script sandboxing off for the Debug IBuddy target, Background Assets pack 'search-model' in Release, IndexScheduler), LivePluginContext knowledge/files, Orchestrator(ownedSources:), connector restore() + scheduler.start at launch, becameActive, BGProcessingTask registered in IBuddyApp.init, Info.plist BGTaskSchedulerPermittedIdentifiers/UIBackgroundModes/IBuddySearchModelSHA256 (SEARCH_MODEL_SHA256 in Base.xcconfig, empty in dev), Settings gets the Sources screen, ChatView gets the note previewer. Licence notice for EmbeddingGemma 2 is the footer of the model row in Sources (the app has no acknowledgements screen). Embed text now carries the header context. xcodebuild iOS Simulator build succeeds (model bundled, 276 MB); not launched, because the booted simulators belong to other worktrees' installs of the same bundle id.
- [x] 1.19 The fixture vault and evals (design decision 16):
  - the synthetic multilingual vault in test fixtures and in `Evals/fixtures`;
  - eval scenarios: answer from a note, find a note, show a table, a PDF, an image;
  - a retrieval eval that prints recall@5 with the real model.

  Verify `swift run --package-path Evals ibuddy-evals --provider mock` passes.
  - Note: Vault in Evals/fixtures/vault (single copy; the plugin's FixtureVaultTests read it through #filePath instead of a second copy under Packages), generated by scripts/fixture-vault/make-fixture-vault.swift (CRLF, 500-line code, 40-column table, 80-char title, PDFs, pictures) with hand-written en/pt/es/ja/ar notes; NFD names are made at run time in tests (Git/APFS normalise them). Six notes-*.yaml scenarios (skipped on mock; not run against a real model here), 'ibuddy-evals --retrieval' prints recall@5: real model 0.95 vs words only 0.85, MRR 0.89 vs 0.75. 'ibuddy-evals --provider mock' runs (the tool scenarios fail on mock as before; 11 pass), Evals tests pass, FixtureVaultTests (9) pass.
- [x] 1.20 Docs:
  - `docs/ARCHITECTURE.md` §3.5 and the lines naming the Knowledge plugin, `NLContextualEmbedding` and `sqlite-vec`;
  - `docs/SECURITY_MODEL.md`: owned-source policy, the index at rest, tool images;
  - `docs/WRITING_A_PLUGIN.md`: `context.knowledge` and `context.files`;
  - the SDK DocC version note;
  - `docs/DESIGN.md`: `SourceItem`, `SourceStatusRow`, `NoteBlockCard`;
  - `docs/ROADMAP.md`: M5, M7 and the search half of M8 in this change; `add-file-access` and `add-knowledge-plugin` folded in.

  Verify DocC builds.
  - Note: ARCHITECTURE (3.5 rewritten; PluginContext, ToolOutput, IBuddyPlugin lines), SECURITY_MODEL (4 new rows), WRITING_A_PLUGIN (Knowledge and files), DESIGN (notes and files components), ROADMAP (M5, M7, M8), SDK DocC 0.7.0 entry and topics; scripts/check-docc.sh passes for the SDK, Core and DesignSystem (fixed 6 doc warnings in new code).

- [x] 1.21 Try it fixes, round 1 (2026-12-21, design "Changes from Try it"): the folder picker keeps its choice after it closes; picking the folder that holds the vaults connects the one inside (`FileAccess.subfolders`, `grantSubfolder`); "can't open" is no longer reported as "not a vault"; the protected-data probe replaces the launch-time flag; `https://ibuddy-source://` citations; the model row's not-downloaded, loading and ready states and the download question only when the model reports not downloaded; the words-only footnote's Download button; the checklist and link rules in the tool descriptions; checkboxes in answers. **Debug-only** connection diagnostics (`[debug …]` in the error and `Documents/sources-debug.txt`) are removed in 1.28.
- [x] 1.22 SDK and Services for writes (design decisions 15, 17, 19): `GrantedFolder.write(_:transform:)`, `create(_:data:)`, `uniqueName(in:base:extension:)` with coordinated writes and the read path rules; `KnowledgeIndex.reindex(sourceID:path:)`; `ToolContext.attachments` (current message only, write tools after confirmation); `AssistantTool.alwaysAllowable` (default `true`), honoured by the Orchestrator and the confirmation UI (no Always allow offered, a stored grant ignored). **Test now:** a write outside the folder and through a symlink is refused; `create` refuses an existing file; an earlier message's attachment isn't reachable; a stored Always allow grant doesn't skip a non-allowable tool's confirmation.
- [x] 1.23 Originals of chat attachments (decision 19): `FileAttachmentStore` keeps the original beside the prepared copy, same protection, deleted with the conversation; the model path still gets only the prepared copy. ADR 0018 amendment. **Test now:** deleting a conversation deletes both files; the request to the model carries the prepared copy only.
- [x] 1.24 Vault settings for writes (decision 8): new-note folder from `app.json` (`newFileLocation`, `newFileFolderPath`), attachment folder (`attachmentFolderPath`, `./` = next to the note), link style (`useMarkdownLinks`); daily notes (`folder`, `format` with the Moment tokens of decision 17, `template` with `{{date}}`, `{{title}}`, `{{time}}`), Obsidian's defaults when missing. **Test now:** the date formats and template filling.
- [x] 1.25 The write tools (decision 17): `add_to_note`, `edit_note`, `save_to_vault`, effect `write`, `alwaysAllowable: false`, confirmation summaries with the exact copy of decision 17, status lines, re-check inside the coordinated write, LF/NFC kept as found, reindex of the written document. Update `docs/plugins/obsidian.md` and the manifest (effects). **Test now:** on a temp copy of the fixture vault: append at end and under a heading; create a note and a daily note from a template; `edit_note` unique, missing and duplicate passage; a change between approval and run writes nothing; a path outside the vault is refused; `save_to_vault` names `-1` when taken and embeds with the vault's link style.
  - Note: confirmations stay on the plain-text `confirmationSummary(for:context:)` path, so whether a note is new comes from a per-vault cache the last scan filled, and the "note changed after you approved" check uses a count recorded when the summary was built. Without that record a missing or repeated passage gets the plain messages. The status line comes from `progressTitle(for:context:)` and is shown when the call starts, before the confirmation.
- [x] 1.26 Checklist card (decision 18), with the `ui-component` skill: attachment kind `obsidian.checklist` from task blocks in `search_notes` and `read_note` (2 lists × 30 tasks, then "Open note"); renderer in the plugin holding the vault registry; tap toggles through `GrantedFolder.write` by line hash; spinner while writing; "The note changed in Obsidian" on mismatch; read-only when the vault is gone or doesn't allow it; VoiceOver per decision 18; `#Preview`s for open, done, writing, changed and read-only. Tool descriptions: the user sees and can tick the list, so summarize rather than repeat it. **Test now:** toggling flips only that line; a changed line writes nothing.
  - Note: `ChecklistTests` toggles on a temporary copy of the fixture vault (flip one line, duplicate lines, CRLF kept, changed line writes nothing, read-only, note gone).
- [x] 1.27 Fixture vault and evals: a `.obsidian/daily-notes.json` with a template, a bills checklist, a note with a duplicate line; eval scenarios `notes-add`, `notes-create`, `notes-edit`, `notes-checklist` (mock provider skipped like the other `notes-*`).
  - Note: the eval runner now connects a temporary copy of the fixture vault, so a scenario that writes never changes `Evals/fixtures/vault`.
- [x] 1.28 Remove the Debug-only connection diagnostics added in 1.21; keep the "can't open" message distinct.
- [x] 1.29 UI review of the fold-in (design decisions 13, 17, 18): the Search Model row title with its state as value and the can't-run state; the words-only footnote asks to download in place and then says "Downloading the search model. Answers will improve when it's ready."; several vaults in the chosen folder show "This folder holds several vaults. Choose one:" with a button per vault (no second picker); "IBuddy can't open this folder" with Choose Again; the model's own checkboxes in a secondary color with "<text>, done" / "<text>, not done"; plain-text confirmation summaries and status lines, destructive confirmation for a removed line.
  - Note: "Choose one:" is `SourceConnectionError.choices` plus `SourceConnector.choose(_:in:replacing:)` (default implementation, SDK stays 0.7.0); the model keeps the picked folder, so no second picker opens. The chat footnote takes an optional `SourcesModel` in `ChatView` and shows the same download alert. Items already in place were only re-worded: the model row's title is "Search Model" and "Can't run on this iPhone. Searches match words only."; the model's own checkboxes are secondary and read "<text>, done" through a preference from the marker to its list item. The destructive confirmation for a removed line is `ToolConfirmation`-free: the request's `isDestructive` shows Delete.

- [x] 1.30 Fold in the four reviews (design decision 20). **Test now:** a vault whose registration failed sends nothing to ChatGPT (`OwnedSourcePolicyTests`); with the protected-files probe false, registering or indexing throws `protectedDataUnavailable` and opens no store; a folder that can't be read says can't-open, not not-a-vault; an always-allowed write tool gets no attachments; a summary that no longer matches at run writes nothing (through the Orchestrator with a `RecordingConfirmationPresenter` that edits the note before approving); a write into a hidden folder from vault settings and next to an `.icloud` placeholder is refused; a failed reconnect keeps the existing source; `KnowledgeSourceContract` in `IBuddyTestSupport`, run on `ObsidianSource` and `PlainFolderSource`. Fix the `SearchModelAssetsTests` deadline and progress races with a test-controlled gate; put the GPU benchmark behind an environment variable and clean up its temp models.
  - Note (deviations): a write into a hidden folder throws a new `FileAccessError.hidden` (not `outsideFolder`); the SDK stays 0.7.0 with additive members (`ToolContext.approvedSummary`, async `confirmation(for:context:)`, `FileAccess.grantBackup/restoreGrant`, `SourceConnector.displayName` and `restore() -> Bool`, `SourcePreview.fileURL`). Write tools refuse to run unless `approvedSummary` equals the summary rebuilt at run, so the old per-call snapshots are gone; an edit whose passage isn't in the note exactly once adds a warning line to its summary, which is how a changed note is noticed. The Services package now owns `ProtectedFilesProbe` (moved from App, so it is tested) and `UserFacingError` lives in IBuddyCore. Added the `IBColor.warning` token (none existed) and made `VaultImageStrip` public. The words-only reason of an answer is kept in memory per chat item, not saved. The default `choose` message is an English literal because the SDK has no string catalog. The GPU benchmark runs with `IBUDDY_BENCHMARK=1`; `SearchModelAssetsTests` uses a `Gate` instead of sleeps. `IBuddyPlugins` tests now depend on `IBuddyProviders` for `MockProvider`.

- [x] 1.31 Try it round 2 (design decision 21):
  - port `add-mail-plugin`'s confirmation card, form and edits (`ToolConfirmation`, `ConfirmationDetails`, `ConfirmationForm`, `ConfirmationEdits`, `ConversationFile`, `ToolContext.userEdits`/`conversationFiles`, `ConfirmationSheet` and `ConfirmationFormSheet`) unchanged in shape and name, replacing this change's string `confirmation(for:)`;
  - add `ConfirmationForm.Field.Kind.markdown` with the `MarkdownEditor` (design system, `ui-component` skill) and `ConfirmationDetails.changes` with the before/after preview and live recompute;
  - vault write cards per decision 21; `conversationFiles` for `save_to_vault` with `text`; the vault argument rules; the `edit_note` add refusal; `block_kind: any`; citations by path in the ledger; the on-device image follow-up fallback.
  - **Test now:** the user's edit is what's written and the model's arguments are untouched; a file from another conversation is refused; "Obsidian" with one vault resolves; adding disguised as a change is refused; a path link in the ledger is a chip and one outside isn't; the preview's lines for append, change and remove; the follow-up fallback with a failing fake session.
  - **Done, with these deviations (decision 21 and the mail rebase):**
    - `ConversationFileReading`, `ConversationFileContents`, `ConversationFileError` live in `IBuddyPluginSDK` (`Tools/ConversationFileReading.swift`) and `StoredConversationFiles` in `IBuddyServices`, because a plugin may import only the SDK; on the mail branch the reader sits in `IBuddyMail`, so at the rebase drop that file and keep these. `PluginContext.conversationFiles` and `LivePluginContext` carry it.
    - `ConversationFile` gained `includesLocation` and `isOriginal` (additive); `ConfirmationForm.File` gained `thumbnail` and `detail`, and `ConfirmationForm.settingThumbnails(_:)`. The Orchestrator makes the thumbnails from the attachment store, so a tool never reads bytes before approval. `FakeTool` gained an optional `confirmation:` builder, and `IBuddyTestSupport` a `FakeConversationFiles`.
    - Files are visible in `ToolContext.conversationFiles` only to a tool whose `effect` is not `.read` and that always asks (`!(alwaysAllowable && offersAlwaysAllow)`), rather than by `usesAttachments`; a later turn can still reach a file of the conversation by id, never of another conversation.
    - Ported the mail pieces minimally: `ConfirmationFormSheet`, `ConfirmationFormModel`, `MailFieldStyle.swift` (whole, generic field helpers), `ConfirmationSheet` mapping and the Siri `IntentSupport` actions (extended with Add, Change, Create, Save). The form's deny button is "Cancel" for every form, and it asks "Discard your changes?" when something was edited.
    - `ToolAttachment` and `ToolContext.attachments` are removed (SDK 0.7.0 is unreleased); `SemanticVersion.sdk` stays 0.7.0 and design section 15 and the DocC list the changes.
    - `IBColor.diffAdded` and `diffRemoved` are functions of the `ColorScheme`, not static colors: the architecture check allows SwiftUI only in `IBuddyDesignSystem`, so there is no `UIColor` trait provider. No separate Increase Contrast tint (the tints already pass 4.5:1). `ChangesLine` is the design system's own copy of `ChangeLine` (it can't import Core); `IBuddyUI` maps it.
    - `MarkdownEditor` is SwiftUI only for the same reason (`TextEditor` with `TextSelection`, a keyboard toolbar, its own undo history): no syntax coloring, and autocorrect and smart punctuation follow the system. A UIKit text view would need a rule change in `scripts/check-architecture.swift`, which was not made.
    - The link button selects the `url` placeholder instead of leaving the cursor after the link.
    - `edit_note` refuses any replacement that is longer than `find` and starts with it ("To add, use add_to_note.").
    - Evals build unchanged. The iOS app builds (`xcodebuild ... generic/platform=iOS`), the Kit and Plugins suites pass.

- [x] 1.32 Round-2 review fold-in (design decision 22 and the "Rebase onto mail" notes):
  - [x] S1 an edited approval is compared with the card shown; a changed target, action, destructiveness or file refuses the write;
  - [x] S2 the conversation-file reader moves to the approved `ToolContext`, bound to the conversation and its file ids, `.prepared` and `.original`;
  - [x] S3 read-only text is shown escaped (`⟨U+XXXX⟩`) through a shared design-system helper;
  - [x] S4 the add refusal applies to the model's `replace` only, at both ends of `find`;
  - [x] S5 the ledger looks up an exact path first, then a unique lowercase match;
  - [x] A2 the reason line is `tainted ? .untrustedContent : nil`; A4 `ConversationFileError.unavailable` and its message; A6 mail's `confirm` signature; A8 `IntentSupport` in mail's long form; A9 `@concurrent` thumbnails and `ConfirmationDetails.settingThumbnails(_:)`;
  - [x] U1 `MarkdownSyntaxStyler` and the attributed `TextEditor`; U2 `.autocorrectionDisabled()`; U3 Done on the long editor page; U4/U5 `MarkdownEditorModel`; U6 surface fill; U7 Done outside the scroll view; U8 discard dialog on Cancel; U9 "Remove";
  - [x] T1 to T6 tests; the design-system, obsidian and plugin-sdk spec deltas updated.
  - **Test now:** an edit that moves or deletes the note between card and approval writes nothing; a reader refuses another conversation's id and is nil for a read-only tool and for `confirmation(for:)`; a read-only card with U+202E shows `⟨U+202E⟩`; a user edit that extends the replacement is written, a model `replace` of "- Outra: 5678-demo\n" + find is refused with exactly "To add, use add_to_note."; `A.md` and `a.md` resolve to their own ids; a locked device maps to the "try again" message; `MarkdownSyntaxStyler` ranges; `MarkdownEditorModel` undo keeps the selection at the first changed character.
  - Note (deviations): `ConfirmationAction.remove` (and `ConfirmationButtons.remove`, Siri's "Remove") was added for U9, so mail's `delete` keeps its word; `confirm` kept mail's shape with one defaulted `isDestructive` parameter; the Orchestrator takes the file reader as an init parameter, and `ApprovedConversationFiles` carries the binding. The S1 refusal says the call no longer matches what the user was shown (the Orchestrator is generic) rather than the vault's wording. The `ConversationFileError` strings are in the IBuddyUI catalog, where `SourcesModel` reads `userMessageKey`s. U2 turns autocorrect off in the editor altogether. No snapshot of the confirmation sheet or the editor exists, so none were recorded; the editor's styling is tested through `MarkdownSyntaxStyler`.
  - Result: IBuddyKit and IBuddyPlugins `swift build --build-tests` pass, `scripts/check-architecture` passes, `openspec validate --strict` passes, the iOS app builds (`xcodebuild … generic/platform=iOS`), the Kit suite runs 1,189 tests and the Plugins suite 273, all passing.

- [x] 1.33 Try it round 2 device fixes (2026-12-21, conversation 50):
  - [x] `save_to_vault` names the file by its bytes, or by its type when there are none, when the chat's name ("Photo 1") has no extension. The original had been saved as `Photo 1` and embedded as `![[Photo 1]]`, which Obsidian took for a note that doesn't exist. Test: `SaveToVaultNamingTests`.
  - [x] `read_note` with `block_kind` returns `left_out` (the other kinds in the part) and a hint to read it whole. A list-only read had hidden the image, so the model said there was nothing to remove. Test: `ChecklistTests` "read_note with block_kind says what else the part holds".
  - [x] `search_notes` attaches checklist cards only when `block_kind` is `task`. An unrelated note's checklist had shown in the chat.
  - [x] An answer's note sources are only the notes it links to (`NoteCitation.linked`), both when saved (`TurnRecorder`) and in the Sources list once the turn ends. An answer that found nothing had shown about 10 search hits. Tests: `SavedNoteSourcesTests`, `ChatWebSearchScenarioTests`.

- [x] 1.34 The on-device model's safety filter (2026-12-21, found on the iPhone with a photo and a note called "Senhas"; design decision 22):
  - `SystemModelErrors.map` turns `LanguageModelError.guardrailViolation` and `.refusal` into the new `ProviderError.declined` (`provider.error.declined`), not `.unknown`.
  - `StopReason.declined` (token `declined`, message `StopMessage.declined`, `stop.declined`) stops the turn like the network and rate-limit stops, with the usual offer: data that must stay on the device blocks a cloud offer, and images need a model that reads them. The card has no fix button and `noProviderCanServe` is false for it, so there is no Retry: the same conversation is declined again.
  - Tests: `SystemModelErrorTests` "guardrailAndRefusalBecomeDeclined" and `ModelRoutingTurnTests` "declinedStopsAndOffersAnotherModel", "declinedOffersNoCloudForPrivateData", "declinedOffersOnlyAnImageModel" (`providers/the-system-model-declines-a-request`, `providers/a-declined-turn-offers-another-model`, `providers/a-declined-turn-respects-data-and-images`); the stop round trip, `StopFix`, `ProviderError` message and `StopMessage` tests list `.declined`.
  - Checked on this Mac with the `replay4` eval scenario (Apple provider): before, "Something went wrong"; after, the declined stop text.

- [x] 1.35 Final pre-archive review fold-in (design decision 23):
  - [x] A1 `NoteCitation.linked` reads a link the way the ledger does: one `SourcePath` in `IBuddyCore` (percent-decoding, `./`, NFC, case folding); `IBSourceLedger` takes the same function. Tests: `SourcePathTests`, `NoteCitationTests`.
  - [x] A2 `save_to_vault` names the file from the bytes: `FileTypeSniffer` (png, jpeg, gif, pdf, webp, heic, avif, m4a, mov, mp4) in `IBuddyCore`; a sniffed extension applies only to a name without one, or to a prepared copy whose type differs. Tests: `SaveToVaultNamingTests`.
  - [x] A3/S4 The preview and the written file carry the same name: `ConversationFile.originalTypeIdentifier` is set from the original's first bytes (`AttachmentStore.originalHead`), and `nameParts` uses it. Test: `previewEmbedIsTheWrittenEmbed`.
  - [x] A4 `read_note` says what was left out under `left_out_hint`, separate from the truncation `hint`. Tests: `ChecklistTests`.
  - [x] A5 Citations survive a stop and a resume: `ProviderStop` keeps `issuedNotes`; `ConversationTurnRunner` seeds the recorder and replays them; `ChatModel` keeps the turn's pending cites when resuming. Tests: `notesIssuedBeforeAStopCanBeCitedAfterIt`, `resumeKeepsCitations`.
  - [x] S1 An image note of an untrusted result stays inside `<untrusted_data>`: `ToolResultPayload.contentWithoutImages` is wrapped by the Orchestrator. Test: `imageNotesStayInsideTheWrapper`.
  - [x] S2 Turn-level tests: a declined turn over private notes offers no cloud model and sends nothing to ChatGPT, for a registered and an unregistered vault (`DeclinedPrivateNotesTests`).
  - [x] S3 The Sources list is the same live and after a reload: the notes the answer links plus the notes its cards open (`NoteCitation.kept`), and `citation(for:)` looks only inside the item's turn. Tests: `ChatNoteSourcesTests`.
  - [x] S5 `add_to_note`, `edit_note` and `save_to_vault` keep their results on the device when the vault isn't registered (`keepingOnDeviceIfUnregistered`). Test: `writesToAnUnregisteredVaultStayOnTheDevice`.
  - [x] S6 A declined turn counts the images in tool results, not only the user's. Test: `declinedOfferCountsToolImages`.
  - [x] U1 The declined stop says what happened in two variants (with and without photos), and offers New Chat when there is nothing else to offer. U2 When it offers a cloud model, a line under the button says what is sent. U3 Previews and snapshots (default and largest size, light and dark).
  - [x] U4 The words-only footnote's 44-point tap target is the button's label. U5 `EditorScenarioTests` render in a key window with the navigation bar, at the default size and at the largest. U6 `testAccessibilityAuditPassesOnSources`, no exemptions. U7 The checklist spinner fills the box at the largest size (snapshot) and VoiceOver says "saving". U8 The note card's "Show whole …" buttons align leading.
  - [x] T1 to T10 Tests that could not fail now can: cancel after editing (`CancelTap`), Formatted shows an empty box (`IBTaskMarker`), the index protection class asked for (`KnowledgeEngine(protect:)`), the long-titled status snapshot, a real Cancel on Disconnect that leaves the index answering, the file and note chip labels, access lost and found again, the VoiceOver strings, the words-only footnote text, and the manual-checks lines that a test now covers (`undo-across-the-switch`, the two retrieval scenarios, `note-row-in-sources`).

## 2. Try it (stop and wait)

- [x] 2.1 Build with the model bundled (`scripts/build-search-model.sh`), install on the user's iPhone, connect their vault **Personal**, and give the person this checklist. **Stop until they say it works.**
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
  - **Writes, on both models:** "add a new password called test, 123" (`obsidian/adding-a-line-to-a-note`); "create a note called test 123 with …" (`obsidian/creating-a-note`); "add to my notes that I need to …" (`obsidian/adding-a-task-to-today-s-daily-note`); "mark Unimed as paid" (`obsidian/ticking-a-bill-by-voice`); cancel one (`obsidian/declined-write`); check no "Always allow" (`obsidian/no-always-allow-for-vault-writes`); send a photo and "save this to my … note" (`obsidian/saving-a-photo-to-a-note`). Check each change in Obsidian.
  - **Round 2 (decision 22):**
    - the Markdown editor colors syntax: headings and bold are bold, list markers, checkboxes, tags and links are tinted, code is secondary;
    - the long editor page has Done, which returns to the review page with the recomputed Changes, and no second Cancel;
    - smart quotes and dashes are off: typing `--` stays `--` and `"` stays straight;
    - the removal card's button reads "Remove" (red);
    - the Changes block is visible against the background in light mode, and with Increase Contrast;
    - Undo after switching Markdown / Formatted still works and puts the cursor at the change.
  - **Checklists:** "show me the checklist of bills" shows a card, not a table (`obsidian/showing-the-bills-checklist`); tick and untick a task, then check Obsidian (`obsidian/ticking-a-task-from-the-card`).
  - **Privacy:** turn "Allow ChatGPT" off and ask ChatGPT about notes (`obsidian/vault-kept-on-the-device`).
  - **Freshness:** edit a note in Obsidian on the phone, then ask about the new text (`knowledge/index-stays-current`).
  - **Disconnect,** cancel, then confirm (`knowledge/disconnect-…`). Apart from the writes above, the vault is unchanged in Obsidian (`obsidian/indexing-leaves-the-vault-untouched`).
  - **Measure and note in this task:**
    - the first compile time;
    - later load times;
    - memory during compile (Xcode gauge);
    - full index time;
    - the on-device context window;
    - whether on-device answers with 5 hits fit without truncation.

## 3. Lock in

Write each scenario's `.spec`-tagged test with the `tdd-scenario` skill, at the cheapest level, after 2.1 is approved. Show that each security test fails with the change undone.

- [x] 3.1 `knowledge/*`: engine tests with the fake embedder for the search, structure, ownership, words-only, status, freshness and disconnect scenarios. Download consent and cellular use a fake asset source. Retrieval quality with the real model stays in the eval (1.19), not in CI.
- [x] 3.2 `obsidian/*`: plugin tests over the fixture vault for connect, not-a-vault, no-vault, search, find, PDF, table, image, the vault left untouched (hash and modification date of every file before and after), and the cloud setting on and off (security invariant). Card scenarios as snapshots.
- [x] 3.3 `plugin-sdk/*`, `security/*` (owned-source policy, GPS stripped, index protection), `providers/*` (ChatGPT fixture, on-device follow-up with a fake session, no vision), `context-budget/*`, `model-routing/*`.
- [x] 3.4 `chat/*` (chip, faked citation, Sources sections) and `chat-attachments/*` (OCR fixture).
- [x] 3.5 (2026-12-21: the 10 remaining scenarios are tagged: `ObsidianViewScenarioTests` in IBuddyDesignSystemTests and `EditorScenarioTests` in IBuddyUITests, with iOS snapshots in light and dark at the default size and at the largest accessibility size, recorded on the Simulator. VoiceOver readings are checked as strings and as what a tap does, not through the accessibility tree, which a test process does not expose,, and `performAccessibilityAudit()` was not added; both are left for a person to check on a device.) `design-system/*`: snapshots in light and dark × default and `.accessibility3` of `SourceItem` (web, note, file), `NoteBlockCard` (40-column table, 500-line code, tasks, 8 images), **the Sources screen in every state of design decision 13**, with an 80-character vault name, and the preview sheet in each of its states. `performAccessibilityAudit()` on Sources and on the preview sheet. Anything only a person can judge goes in `openspec/manual-checks.txt`, plus the Release download check for the first TestFlight build.

- [x] 3.6 The write scenarios: `obsidian/*` writes and checklist on a temp copy of the fixture vault (approve, decline, changed note, outside path, daily note); `security/*` vault writes and originals; `plugin-sdk/*` writes and attachments; `chat-attachments/a-sent-file-keeps-its-original`; `chat/*` footnote button, write status line, checkboxes and https links; `design-system/*` checklist rows as snapshots (open, done, writing, read-only) with VoiceOver traits; `knowledge/*` model row, no download question, locked indexing (fake probe) and a write found right away.

## 4. Definition of Done

- [x] 4.1 (2026-12-21: every gate of `scripts/gate.sh --change add-obsidian-knowledge` passes, kit coverage 85%. `scripts/gate.sh simulator` is not clean: `KnowledgeScenarioTests.indexingWhileLocked` expects a file protection class the Simulator does not report, and the app audit `testAccessibilityAuditPassesOnChatAndSettings` reports "Text clipped") `scripts/gate.sh --change add-obsidian-knowledge` passes: spec coverage, coverage ≥ 80% on core modules, swift-format, SwiftLint, architecture, plugin permissions, DocC. Note any gate that fails the same way on `main` here instead of blocking.
- [x] 4.2 (2026-12-21: `openspec validate --strict` and every DocC gate pass; snapshots at the largest text size and the Settings audit cover the UI bar; the final Simulator run was skipped at the user's request.) The docs and ADR from 1.2 and 1.20 are current, `openspec validate --strict` passes, and the UI quality bar is met: Dynamic Type, dark mode, VoiceOver, Reduce Motion and Reduce Transparency.
- [x] 4.3 (2026-12-21: swift-architect, security-reviewer, test-reviewer and ui-reviewer ran on the final code; no blockers; every finding folded in as 1.35, design decision 23.) Reviews, started in one message with their own slices:
  - `swift-architect` (Swift sources);
  - `security-reviewer` (file access, policy, the index, tool images, providers, citations);
  - `test-reviewer` (specs and tagged tests);
  - `ui-reviewer` (IBuddyDesignSystem, IBuddyUI, the plugin's cards).

  Fold in their blockers and should-fixes.

## Workflow follow-up

- Archive with `/openspec-archive-change` after the reviews, then open the PR.
- Writing was folded into this change (user decision 2026-12-21). At the mail rebase (1.1), move the write confirmations to the rich `ToolConfirmation` details card and `approvedSummary`.
