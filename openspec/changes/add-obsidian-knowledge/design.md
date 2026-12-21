# Design

## Context

See proposal.md for why. The evidence behind every number below is the spike's report (`Spikes/ObsidianRAG/REPORT.md`, untracked; its numbers are copied into ADR 0023) and its plan, which went through a gap review, two consistency rounds and a UI review.

What exists today:
- `KnowledgeService`, `KnowledgeHit` and `KnowledgeSource` are protocol skeletons in `IBuddyPluginSDK/Capabilities/CapabilityProtocols.swift`. `KnowledgeService` is a `PluginService` that any plugin could provide or require.
- `FileAccess` is a skeleton in `IBuddyServices/Stubs/PlannedServices.swift`, which plugins can't import.
- `ToolOutput` carries text (`forModel`), cards, actions, trust and `cloudAllowed`, but no images. `EffectivePolicy` combines the tool's declared trust, the plugin's policy and the result's claim.
- The on-device provider runs tools inside one response through `TurnBridge`, which hands the model a `String`. The spike showed the model does not see an image returned from a tool (0 of 8 runs), but does see one attached to a follow-up `respond` (2 of 2).
- Chat attachments are read on the device (ADR 0018). `PDFTextReader` runs OCR without automatic language detection.
- Web citations: the provider emits citation events, `ChatModel` collects them into `answer.sources`, and `IBMarkdownTheme` turns inline citation links into chips.
- `add-mail-plugin` (in flight) takes ADR 0022 and moves the SDK to 0.6.0.

## Goals / Non-Goals

**Goals:**
- One retrieval engine that any plugin or app feature can use for its own sources, with no knowledge of Obsidian and no per-language code.
- Search quality at least as good as the spike's chosen setup on the fixture vault and on the user's vault (checked in Try it).
- The vault is only ever read.

**Non-Goals:**
- An agent-level cross-source tool (`search_knowledge`): it arrives with the second source.
- Scaling past about 50,000 chunks: searching every chunk is enough up to there; an approximate index is a later change if a vault gets bigger.
- A conversation-scoped index for attachments (its own database file and protection class arrive with attachments).

## Decisions

### 1. Retrieval is a platform service (ADR 0023, supersedes ADR 0009)
`IBuddyCore` allows only Foundation, and the engine needs SQLite, Accelerate and Core ML. A plugin can be turned off and resolved by any other plugin, which breaks ownership. So:

| Piece | Module | Why there |
|---|---|---|
| `KnowledgeSource`, `SourceDocument`, `Block`, `BlockKind`, `Location`, `KnowledgeHit`, `SearchRequest`, `SourceStatus`, `KnowledgeIndex` (the scoped handle protocol), `FileAccess` | IBuddyPluginSDK | Plugins import only the SDK; pure value types and protocols |
| `KnowledgeEngine` (registration, chunking, header, search, fusion), `KnowledgeStore` (SQLite), `Embedder` + `GemmaEmbedder`, `BPETokenizer`, `SearchModelAssets`, `IndexScheduler`, `SharedOCR`, `BookmarkFileAccess` | IBuddyServices | Apple frameworks allowed, no UI |
| Owned-source policy, tool images into requests, citation ledger | IBuddyAgent | Where tool results become requests |
| Tool images for ChatGPT and the on-device model | IBuddyProviders | Request translation |
| Sources screen, note preview sheet, Notes in the Sources list, the words-only footnote | IBuddyUI | Screens |
| `SourceItem` (gains `kind` web/note/file and a location label; web items unchanged), `SourceStatusRow`, `NoteBlockCard`, vault image thumbnails | IBuddyDesignSystem | Shared and plugin-facing |
| Obsidian parser, vault settings, `search_notes`, `read_note`, block conversion, cards | `IBuddyPluginObsidian` | Imports only IBuddyPluginSDK (+ Foundation) |
| Composition (`PluginContext` gets `knowledge` and `files`), `BGTaskScheduler` registration, Background Assets | App | Composition root |

`scripts/check-architecture.swift` needs no new rule: Services already may not import UI frameworks, and the plugin imports only the SDK.

Alternatives: keep the Knowledge plugin (can be disabled, any plugin can read every source); put the engine in IBuddyCore (forbidden frameworks); a Swift package of its own (one more module boundary for no gain yet).

### 2. Ownership and policy
- `PluginContext.knowledge` is a `KnowledgeIndex` bound to the calling plugin's id. Every call carries that id; the engine stores `ownerPluginID` with each source and filters every query by it. There is no API that lists or searches all sources outside IBuddyServices/IBuddyAgent.
- `PluginContext.files` is a `FileAccess` that keeps bookmarks per plugin id and resolves only the calling plugin's bookmarks. It reads and writes through `NSFileCoordinator`.
- `EffectivePolicy` gains one input: every source the plugin owns (`dataPolicy`, `trust`). The agent asks the engine for the owner's sources when it computes a tool result's policy. This covers `read_note`, which reads files through `files` and never through the engine. Per-hit stamping is left for `search_knowledge`.
- The vault source's `dataPolicy.cloudAllowed` comes from the per-vault setting (on by default, user decision). `trust` is always `.untrusted`.

### 3. The seam: sources emit blocks, the engine makes chunks
- A source returns `SourceDocument`s: id, title, location (vault-relative path), modification date, content hash, `metadata` (string pairs the source chooses; Obsidian puts aliases, tags and properties there; `headerKeys` says which ones go into the header), and an ordered list of `Block`s (kind, text, heading path, location as a line range or a page).
- The engine builds chunks of about 1,200 characters from consecutive blocks, never splitting a table, list, task list, code block or callout (a single larger block becomes its own chunk, cut only at row or line boundaries past 4,000 characters). Each chunk starts with a header: `title › heading › heading · key: value`, built from the document, with no model call.
- A test asserts the engine's sources contain no Obsidian-specific names (the spike's grep check), and a plain-folder test source runs on the same engine.

### 4. Index and search
- One SQLite database per owner and scope (only `global` in this change) in the App Group, through the system `SQLite3` C API. Tables: `sources`, `documents`, `chunks` (text, header, block kind, location, vector `BLOB`), and two FTS5 tables over header + text: `unicode61 remove_diacritics 2` and `trigram`. Queries under 3 characters use `LIKE`.
- Vectors: 768 dimensions, `Float32`, normalized; brute-force cosine with Accelerate over vectors loaded once per source and kept in memory while the app runs (about 3 MB for this vault, 154 MB at 50,000 chunks; past 20,000 chunks the engine stores and searches the first 256 dimensions instead, which the spike measured as equal within noise).
- Search: vector ranking, plus the two keyword rankings with a document-frequency filter (terms in more than 15% of chunks ignored) as one keyword group at weight 0.25, fused by reciprocal rank fusion (k = 60). Then the per-document cap (1 for `kind: note`, 2 for `kind: passage`), top 5. No reranker, no title/link/recency boosts (the spike found them harmful).
- Results to the model: title, path, heading path, block kind, the chunk text (at most 1,200 characters; a table or task list whole up to 4,000), a citation link, and `semantic: true|false` with the reason. Expanding to the whole section happens only through `read_note`.

### 5. The search model
- EmbeddingGemma 2 text encoder, converted with `torch.export` + coremltools (the spike's fixes: logical ops, a precomputed additive mask, eager attention), masked mean pooling and L2 normalization inside the model, fp16 compute with 8-bit weights (273 MB), **one model with enumerated sequence lengths 128, 256 and 512** so it compiles once (the spike's three bucket models took 57–63 s to load). If enumerated shapes fail to convert, three models are shipped and compiled once each.
- Compute units `.all`. Because fp16 on the CPU alone degrades silently (cosine 0.976), the embedder runs a **self-check** after every load: a fixed probe text must match its stored reference vector (cosine ≥ 0.999). On failure it reloads with `.cpuAndGPU`, then gives up and search stays words-only with the reason "the search model can't run on this device".
- The `.mlpackage` is compiled once with `MLModel.compileModel(at:)` into Application Support and reused; it is recompiled only when the asset's hash changes. This is what keeps later loads near the spike's 1.2–1.5 s.
- Prompts from the model card: queries as `task: search result | query: …`, documents as `title: … | text: …` (the exact strings come from the card at conversion time and are stored with the asset).
- **Tokenizer**: an in-house byte-level BPE. The vocabulary and merges are shipped as two files keyed on hex-encoded UTF-8 bytes (Foundation JSON and `String` keys collapse vocabulary entries that differ only by invisible characters: 431 of 1,086 matches before the fix). Merging uses a priority queue over adjacent pairs plus a cache of recent words, so tokenizing stays well under the encoder's time (the naive version took 35 ms per text). A parity test compares token ids for the fixture texts with ids produced by the Hugging Face tokenizer and committed as a fixture.
- No new package: Core ML, Accelerate and SQLite3 are system frameworks. The weights are approved in ADR 0023 (Apache 2.0, notice in the app's acknowledgements).

### 6. Delivering the model
- `SearchModelAssets` has two backends behind one protocol: **bundled** (Debug: `scripts/build-search-model.sh` converts the model with pinned versions into `Config/SearchModel/`, which is git-ignored, and a build phase copies it into Debug builds when present) and **Background Assets** (Release: an Apple-hosted asset pack). Both end with the same files: the `.mlpackage`, the tokenizer files, the probe vector and a manifest with the SHA-256 the app was built with; a mismatch is rejected.
- The download starts only after the user agrees in Sources, asks before cellular, shows size and progress with Cancel, and resumes. Without the model, search is words-only.
- The Release path can't be tried until the first TestFlight build (ROADMAP "Later"). It is covered by a test with a fake asset source and a manual check added to `openspec/manual-checks.txt` for the first TestFlight build.

### 7. Indexing
- Triggers: connecting a source, app launch, the app becoming active (cheap check of modification dates and sizes), Reindex, and a `BGProcessingTask` (`<bundle>.knowledge.index`, requires external power: no, network: no) that continues a first index or catches up.
- Incremental: a document is re-read when its size or modification date changed, and re-embedded only when its content hash changed. Deleted files are removed. OCR results are cached by file hash (the first OCR of the vault took 3.5 minutes).
- iCloud: files that aren't downloaded are requested with `startDownloadingUbiquitousItem` and counted as "still in iCloud" until they arrive.
- Normalization: text to LF line endings and NFC; paths compared in NFC.
- Extensions never load the embedder; a search from an extension is words-only. Siri turns run in the app's process: if the model isn't loaded within 2 s, that search is words-only with the reason "the search model is loading".
- Protection: the database directory and its `-wal` and `-shm` files use `completeUntilFirstUserAuthentication`. The background task checks protected-data availability before opening the database.

### 8. The Obsidian source
- Files: Markdown (`.md`), PDFs and Office files through the existing extractors, images (`png`, `jpg`, `jpeg`, `heic`, `gif`, `webp`) through their file name, the notes that embed them, the text around the embed and OCR. Skips `.obsidian/`, `.trash/` and dot-folders.
- Parsing (in-house, line-based, as in the spike): frontmatter (a YAML subset: scalars and lists; anything else is kept as text and counted as a parse failure), headings, paragraphs, lists, tasks with their state, tables, fenced code, callouts, embeds, wikilinks and Markdown links, block ids. Wikilinks resolve the way Obsidian does (exact path, then shortest unique match).
- Vault settings: `.obsidian/app.json` (attachment folder, link format) and `.obsidian/daily-notes.json` (folder, format), with Obsidian's defaults. Change 1 only reads them for display and link resolution; writing uses them in `extend-obsidian-write`.
- Vault name: the folder's name, which is how Obsidian names a vault; used for `obsidian://open?vault=…&file=…`.

### 9. Tools
- `search_notes(query: String, kind: "note"|"passage" = "passage", folder?, tag?, from?, to?, blockKind?)`, effect `read`, trust `untrusted`. The model writes the query itself (ADR 0020); the spike's G3 showed model-written queries score the same as hand-written ones.
- `read_note(path: String, section?: String, block?: String, blockKind?: String)`, effect `read`, trust `untrusted`. Paths are vault-relative; any path that resolves outside the vault (`..`, symlinks) is refused. Returns at most 8,000 characters of text, plus up to 4 images the returned part embeds.
- Two tools keep Obsidian well under the on-device limit of 6, so it can be open next to Calendar (4). When a device turn would need more tools than fit (Obsidian, Calendar and Reminders at once), the existing plugins-as-skills budget applies: a plugin whose tools don't fit isn't opened (`tool-routing`). This change adds no stop card for it.
- `search_notes` returns no card: the answer and its citations are the UI. When any hit matched by words only, the agent records the reason with the answer, and the chat shows one footnote under it (`chat` spec).
- Status lines: "Searching your notes…", "Reading *title*…". The user-facing name is "Obsidian" everywhere.

### 10. Images from tools
- `ToolOutput.images: [ToolImage]` (additive, default empty). The agent prepares each one with the existing `ImagePreparer` (2048 px, re-encoded without metadata) and counts it in the context budget (600 tokens on the device, as attachments); images that don't fit are replaced by their file name and text.
- ChatGPT: the tool's `function_call_output` becomes an array of `input_text` and `input_image` items. A recorded fixture pins the request shape before the provider relies on it.
- On-device: when a tool result has images, the bridge returns the text with one fixed line ("The images from this result follow in the next message."), the provider drops what the model writes for the rest of that response without showing it, and starts a follow-up `respond` in the same session with the images attached and the instruction to answer the user's request with them. That follow-up is the answer the user sees. It is labelled untrusted like any tool output.
- A model without vision gets the text only; the turn is never moved (model-routing delta).

### 11. Note citations
- Every hit and every `read_note` result carries a citation link `ibuddy-source://<id>`, where `<id>` is an opaque id the agent issues for that turn and maps to (source, document, location) in a per-turn ledger. Titles never become link targets.
- The model is told, in the tool description, to cite as `([title](ibuddy-source://id))`. `IBMarkdownTheme` turns such links into chips the same way as web citations, but only when the id is in the answer's ledger; otherwise the link renders as plain text. The resolved sources are saved with the answer (`answer.sources` gains a `kind`), and the Sources sheet groups them: Notes, then Web.
- Tapping opens the note preview sheet (IBuddyUI), which renders the note through the plugin's block conversion, scrolled to the section, with "Open in Obsidian" in the toolbar when `canOpenURL("obsidian://")` (needs `LSApplicationQueriesSchemes`), otherwise Quick Look for PDFs and images.

### 12. Showing note blocks
The plugin converts Obsidian syntax to standard Markdown before display: wikilinks → `ibuddy-source` links (resolved within the vault), embedded images → vault images, callouts → block quotes with their title, `%%comments%%` removed, `==highlight==` kept as text. Rendered with `MarkdownText` and `IBMarkdownTheme` inside `IBCard`; tables and code scroll sideways; at most about 20 table rows or 40 code lines, then "Show whole table" opens the preview. Tasks are read-only rows (`checkmark.circle.fill` / `circle`, accessibility value "done"/"not done", no button trait). Remote images become links (existing security rule).

### 13. The Sources screen
A generic screen in Settings › Sources, driven by `SourceStatus` values the engine publishes; the Obsidian plugin adds no screen of its own. Progress is counted in **files** (notes, PDFs, Office files and images together). Rows use `SourceStatusRow`: one accessibility element, the status as its value, progress changes never announced. Spinners and bars are system `ProgressView`s, no custom motion. Copy:

| State | Row text | Action |
|---|---|---|
| Not connected | `EmptyState`: "Choose Vault Folder…", hint "Vaults are usually in iCloud Drive › Obsidian or On My iPhone › Obsidian" | Choose Vault Folder… |
| Not a vault | "This folder isn't an Obsidian vault" | Choose Again |
| Needs access | "Can't open *Personal*" | Choose Again |
| Ask to download | alert "Download the search model?" / "273 MB. Lets IBuddy find notes by meaning. Until then it matches words only." | Download, Not Now |
| Cellular | alert "Download over cellular? 273 MB" | Use Cellular, Wait for Wi-Fi |
| Waiting | "Waiting for Wi-Fi" | Cancel |
| Downloading | "Downloading search model · 120 of 273 MB" + bar | Cancel |
| Download failed / rejected | "Couldn't download the search model" | Try Again |
| No storage | "Not enough storage. The search model needs 273 MB" | Try Again |
| Preparing | "Preparing the search model…" (indeterminate) | — |
| Adding meaning | "Adding search by meaning · 40 of 338 files" + bar | — |
| Indexing | "Indexing 40 of 338 files" + bar | — |
| Paused | "Paused · continues when IBuddy is open" | — |
| Up to date | "Updated 5 min ago · 163 notes, 25 PDFs, 150 images" | Reindex |
| In iCloud | "12 files are still in iCloud" | Download |
| Unreadable | "3 files couldn't be read" | opens a list: file name + reason |
| Words only | "Searching by words only: <reason>" (reasons in the `knowledge` spec) | "Download Search Model…" when not downloaded |
| Index error | "Couldn't update the index" | Try Again |

- Cloud switch: "Allow ChatGPT (OpenAI) to read this vault", on by default, footer "When ChatGPT answers, the notes it reads are sent to OpenAI. Turning this off doesn't recall what was already sent."
- Disconnect: red confirmation "Disconnect *Personal*? The search index on this iPhone is deleted. Your notes aren't changed." with Disconnect (destructive) and Cancel.
- Reindex: confirmation "Reindex *Personal*? This reads every file again. Search keeps working by words meanwhile."
- No vault, in chat: `search_notes` returns "No Obsidian vault is connected" with an "Open Sources" action.
- After the model arrives on a vault indexed by words only, the engine adds vectors in a pass shown as "Adding search by meaning".

### 13a. The note preview sheet
Presented like the Sources sheet: medium and large detents, opaque grouped background, Done, and "Open in Obsidian" as a toolbar button with the link trait when `obsidian://` can be opened. The note is read and converted off the main actor with a `ProgressView` meanwhile, then scrolled to the cited section with VoiceOver focus on its heading. A PDF opens in Quick Look at the cited page; an image full screen. Missing note, moved note or disconnected vault: `EmptyState` "This note is no longer available", no Open in Obsidian. Lost access: "Can't open *Personal*" with Open Sources.

### 13b. Vault images in cards
Thumbnails use the `AttachmentThumbnail` sizing rules, at most 6 then "Show all N"; a tap opens full-screen Quick Look with Share; VoiceOver label "<file name>, in <note title>", never OCR text; decoding off the main actor; "Sent to ChatGPT (OpenAI)" under them when a cloud model received them. The Notes section of the Sources sheet carries the same footer when ChatGPT read vault content in that answer.

### 14. Text recognition
One `SharedOCR` in IBuddyServices with `automaticallyDetectsLanguage = true` and `usesLanguageCorrection = true`, used by `PDFTextReader` (chat attachments) and the index. ADR 0018 gets a note.

### 15. PluginSDK changes (0.6.0 → 0.7.0)
- **Breaking:** `KnowledgeService` is removed as a `PluginService` (no plugin used it); `KnowledgeHit` gains fields and a new initializer; `PluginContext` gains `knowledge` and `files` (only IBuddyServices conforms); `FileAccess` moves into the SDK with per-plugin bookmarks.
- **Additive:** `ToolOutput.images`; the knowledge value types; `SourceStatus`.
- `SemanticVersion.sdk` becomes 0.7.0; the Reminders, Calendar (and Mail) plugins move with it. DocC, `WRITING_A_PLUGIN.md` and the SDK version note are updated.

### 16. Evals and fixtures
- A synthetic, multilingual fixture vault (`Packages/IBuddyKit/Tests/Fixtures/Vault` and copied for evals): notes in English, Portuguese, Spanish, Japanese and Arabic, an 80-character title, deep headings, a 40-column table, a 500-line code block, task lists, callouts, wikilinks, a PDF with pages, a scanned PDF, images with text, CRLF and NFD names. It feeds tests, previews and snapshots.
- Tests use a deterministic fake embedder; search quality with the real model is measured by an eval that runs the fixture queries (recall@5), not in CI, where the model isn't available.
- Eval scenarios for each kind of question (answer from a note, find a note, show a table, PDF, image).

## Risks / Trade-offs

- **Cold compile and memory on the iPhone are unmeasured** (11–63 s and up to 9 GB during an fp32 compile on the Mac). → One enumerated-shape model compiled once after download, in the background, then reused; Try it measures first compile, later loads and memory on the user's iPhone; words-only while it compiles.
- **fp16 on the CPU degrades silently.** → Self-check against a stored probe vector after every load; fall back to `.cpuAndGPU`, then words-only.
- **The Release download can't be tried before TestFlight.** → Fake asset source in tests; manual check at the first TestFlight build; Debug bundles the model so Try it works.
- **The eval set is small and was written by the spike's agent, which knew the notes** (66 queries; 1 query = 1.5 points). → The fixture eval and Try it on the user's vault; the user reviews the spike's queries.
- **Results and the on-device window.** Five hits average about 1,300 tokens (p95 about 2,100) against a 4,096 window that also holds instructions and schemas. → Existing context-budget truncation of tool results; Try it checks real turns; if needed, fewer hits on the device.
- **The on-device image follow-up throws away part of a response.** → The thrown-away text is never shown or saved; measured in Try it; ChatGPT doesn't need it.
- **A vault edited in Obsidian while indexing.** → Hash per document, coordinated reads, a changed file is picked up on the next pass.
- **Large vaults.** First OCR is slow (3.5 min for 151 images and 25 PDFs). → Cached by file hash, background task, progress in Sources.

## Migration Plan

No stored data to migrate: nothing used the knowledge skeletons. Merge after `add-mail-plugin`, rebase, take SDK 0.7.0 and ADR 0023. Rollback: disable the Obsidian plugin in Settings (the index is kept until the vault is disconnected); reverting the change removes the Sources screen and the index directory.

## Open Questions

- 768 or 256 dimensions by default: the spike measured them equal within noise; 768 is the default until the fixture eval or Try it says otherwise. Changing it only rebuilds the index.
