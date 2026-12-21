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
- `add-mail-plugin` (in flight) takes ADR 0022 and moves the SDK to 0.6.0, and brings the rich confirmation (`ToolConfirmation` with labeled details, `approvedSummary`). Until it merges, a tool confirms with `confirmationSummary(for:context:) -> String?` and the existing sheet.
- Chat attachments keep only the prepared copy (2048 px, no metadata).

## Goals / Non-Goals

**Goals:**
- One retrieval engine that any plugin or app feature can use for its own sources, with no knowledge of Obsidian and no per-language code.
- Search quality at least as good as the spike's chosen setup on the fixture vault and on the user's vault (checked in Try it).
- The vault changes only through a write the user approved or a checkbox the user tapped. Indexing, search and reading never change it.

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
- Protection: the database directory and its `-wal` and `-shm` files use `completeUntilFirstUserAuthentication`. Before opening the database the engine checks that files of that class can be read, by reading (or creating) a small probe file with the same protection: true whenever the phone has been unlocked once since restart, locked or not. `UIApplication.isProtectedDataAvailable` is not used: it answers for the stricter `complete` class, and read at launch it can be false before the app is active and then never change while the phone stays unlocked (Try it: every connect failed with "protected data unavailable").

### 8. The Obsidian source
- Files: Markdown (`.md`), PDFs and Office files through the existing extractors, images (`png`, `jpg`, `jpeg`, `heic`, `gif`, `webp`) through their file name, the notes that embed them, the text around the embed and OCR. Skips `.obsidian/`, `.trash/` and dot-folders.
- Parsing (in-house, line-based, as in the spike): frontmatter (a YAML subset: scalars and lists; anything else is kept as text and counted as a parse failure), headings, paragraphs, lists, tasks with their state, tables, fenced code, callouts, embeds, wikilinks and Markdown links, block ids. Wikilinks resolve the way Obsidian does (exact path, then shortest unique match).
- Vault settings: `.obsidian/app.json` (attachment folder, new-note location, link format) and `.obsidian/daily-notes.json` (folder, format, template), with Obsidian's defaults. They drive link resolution and where writes go (decision 17).
- Connecting: when the chosen folder isn't a vault but holds vaults (on iPhone, iCloud Drive › Obsidian is the folder Obsidian keeps its vaults in), the one vault inside is connected; with several, Sources lists them and the user taps one (decision 13). Access is granted to the vault folder itself, while the chosen parent's access is held. Not being able to open the folder says "IBuddy can't open this folder", never "not a vault".
- Vault name: the folder's name, which is how Obsidian names a vault; used for `obsidian://open?vault=…&file=…`.

### 9. Tools
- `search_notes(query: String, kind: "note"|"passage" = "passage", folder?, tag?, from?, to?, blockKind?)`, effect `read`, trust `untrusted`. The model writes the query itself (ADR 0020); the spike's G3 showed model-written queries score the same as hand-written ones.
- `read_note(path: String, section?: String, block?: String, blockKind?: String)`, effect `read`, trust `untrusted`. Paths are vault-relative; any path that resolves outside the vault (`..`, symlinks) is refused. Returns at most 8,000 characters of text, plus up to 4 images the returned part embeds.
- The write tools are decision 17. Five tools fit the on-device limit of 6, so on the device Obsidian is open alone or with one single-tool plugin. When a device turn would need more tools than fit (Obsidian and Calendar at once), the existing plugins-as-skills budget applies: a plugin whose tools don't fit isn't opened (`tool-routing`). This change adds no stop card for it.
- The tool descriptions tell the model to cite notes with the exact link and never with `https://` in front, and, when a result carries a checklist card, not to repeat the tasks as a list or a table.
- `search_notes` returns no card: the answer and its citations are the UI. When any hit matched by words only, the agent records the reason with the answer, and the chat shows one footnote under it (`chat` spec).
- Status lines, plain text: "Searching your notes…", "Reading <title>…", "Adding to <title>…", "Adding to today's daily note…", "Creating <title>…", "Changing <title>…", "Saving <file name> to your vault…". The user-facing name is "Obsidian" everywhere.

### 10. Images from tools
- `ToolOutput.images: [ToolImage]` (additive, default empty). The agent prepares each one with the existing `ImagePreparer` (2048 px, re-encoded without metadata) and counts it in the context budget (600 tokens on the device, as attachments); images that don't fit are replaced by their file name and text.
- ChatGPT: the tool's `function_call_output` becomes an array of `input_text` and `input_image` items. A recorded fixture pins the request shape before the provider relies on it.
- On-device: when a tool result has images, the bridge returns the text with one fixed line ("The images from this result follow in the next message."), the provider drops what the model writes for the rest of that response without showing it, and starts a follow-up `respond` in the same session with the images attached and the instruction to answer the user's request with them. That follow-up is the answer the user sees. It is labelled untrusted like any tool output.
- A model without vision gets the text only; the turn is never moved (model-routing delta).

### 11. Note citations
- Every hit and every `read_note` result carries a citation link `ibuddy-source://<id>`, where `<id>` is an opaque id the agent issues for that turn and maps to (source, document, location) in a per-turn ledger. Titles never become link targets.
- The model is told, in the tool description, to cite as `([title](ibuddy-source://id))`. Models sometimes put `https://` in front (seen in Try it); `Citations` reads `https://ibuddy-source://id` as `ibuddy-source://id`, so it never reaches the browser. `IBMarkdownTheme` turns such links into chips the same way as web citations, but only when the id is in the answer's ledger; otherwise the link renders as plain text. The resolved sources are saved with the answer (`answer.sources` gains a `kind`), and the Sources sheet groups them: Notes, then Web.
- Tapping opens the note preview sheet (IBuddyUI), which renders the note through the plugin's block conversion, scrolled to the section, with "Open in Obsidian" in the toolbar when `canOpenURL("obsidian://")` (needs `LSApplicationQueriesSchemes`), otherwise Quick Look for PDFs and images.

### 12. Showing note blocks
The plugin converts Obsidian syntax to standard Markdown before display: wikilinks → `ibuddy-source` links (resolved within the vault), embedded images → vault images, callouts → block quotes with their title, `%%comments%%` removed, `==highlight==` kept as text. Rendered with `MarkdownText` and `IBMarkdownTheme` inside `IBCard`; tables and code scroll sideways; at most about 20 table rows or 40 code lines, then "Show whole table" opens the preview. Task lists are the checklist card of decision 18. In an answer's own Markdown, `- [ ]` and `- [x]` show as checkboxes (`IBMarkdownTheme.taskListMarker`, VoiceOver "Done" / "Not done"); those are not tappable, because they are the model's text, not the note. Remote images become links (existing security rule).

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
| Not downloaded (model row) | "Not downloaded. Searches match words only." | Download Search Model… |
| Can't run (model row) | "Can't run on this iPhone. Searches match words only." | — |
| Loading (model row) | "Loading the search model…" (indeterminate) | — |
| Ready (model row) | "Ready" | — |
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
- The model row's title is "Search Model" and its state is the row's value.
- The words-only footnote in chat asks "Download the search model?" in place (the same alert as Sources), and after Download the footnote says "Downloading the search model. Answers will improve when it's ready."
- Folder picking: with several vaults in the chosen folder, Sources shows "This folder holds several vaults. Choose one:" with one button per vault, using the parent access it already holds; "IBuddy can't open this folder" comes with Choose Again.
- The Search model row is shown whenever a source is connected and always says where the model is (the rows above marked "model row", and the download states). The download question after connecting is asked only when the model itself reports "not downloaded"; a build that bundles the model never asks. A source's words-only line no longer repeats the Download button; the model row has it.
- The folder picker's presentation is separate from which plugin and source it is choosing for: SwiftUI closes the picker before it hands over the folder, so clearing the choice on dismiss dropped the folder (found in Try it).

### 13a. The note preview sheet
Presented like the Sources sheet: medium and large detents, opaque grouped background, Done, and "Open in Obsidian" as a toolbar button with the link trait when `obsidian://` can be opened. The note is read and converted off the main actor with a `ProgressView` meanwhile, then scrolled to the cited section with VoiceOver focus on its heading. A PDF opens in Quick Look at the cited page; an image full screen. Missing note, moved note or disconnected vault: `EmptyState` "This note is no longer available", no Open in Obsidian. Lost access: "Can't open *Personal*" with Open Sources.

### 13b. Vault images in cards
Thumbnails use the `AttachmentThumbnail` sizing rules, at most 6 then "Show all N"; a tap opens full-screen Quick Look with Share; VoiceOver label "<file name>, in <note title>", never OCR text; decoding off the main actor; "Sent to ChatGPT (OpenAI)" under them when a cloud model received them. The Notes section of the Sources sheet carries the same footer when ChatGPT read vault content in that answer.

### 14. Text recognition
One `SharedOCR` in IBuddyServices with `automaticallyDetectsLanguage = true` and `usesLanguageCorrection = true`, used by `PDFTextReader` (chat attachments) and the index. ADR 0018 gets a note.

### 15. PluginSDK changes (0.6.0 → 0.7.0)
- **Breaking:** `KnowledgeService` is removed as a `PluginService` (no plugin used it); `KnowledgeHit` gains fields and a new initializer; `PluginContext` gains `knowledge` and `files` (only IBuddyServices conforms); `FileAccess` moves into the SDK with per-plugin bookmarks.
- **Additive:** `ToolOutput.images`; the knowledge value types; `SourceStatus`; `FileAccess.subfolders(of:containing:)` and `grantSubfolder(_:of:id:)` (decision 8); `GrantedFolder` writes and `KnowledgeIndex.reindex(sourceID:path:)` (decision 17); `ToolContext.conversationFiles` (decision 19, replacing the 1.30 `ToolContext.attachments`; the original's bytes are read only through the `ConversationFileReading` on the approved `ToolContext`, which refuses a file of another conversation or one the call didn't list); the confirmation card from `add-mail-plugin` (decision 21: `ToolConfirmation`, `ConfirmationDetails`, `ConfirmationForm`, `ConfirmationEdits`, `ConversationFile`, `ToolContext.userEdits`, `ToolConfirmationError.needsApp`, `ToolOutput.needsApp`, and the actions `add`, `change`, `create`, `save`, `remove`, a `markdown` field kind, `ConfirmationDetails.changes` and `ConfirmationForm.livePreview`); a tool's `alwaysAllowable` (default `true`; the vault writes set `false`, and the agent then neither offers Always allow nor honours a stored grant).
- **Exhaustive switches:** the new `ConfirmationAction` cases (`add`, `change`, `create`, `save`, `remove`) and `ConfirmationForm.Field.Kind.markdown` need a `default:` in any exhaustive `switch` over those enums (plugins, `ConfirmationSheet`, `IntentSupport`); `ToolAction.openSources` already did.
- `SemanticVersion.sdk` becomes 0.7.0; the Reminders, Calendar (and Mail) plugins move with it. DocC, `WRITING_A_PLUGIN.md` and the SDK version note are updated.

### 16. Evals and fixtures
- A synthetic, multilingual fixture vault (`Packages/IBuddyKit/Tests/Fixtures/Vault` and copied for evals): notes in English, Portuguese, Spanish, Japanese and Arabic, an 80-character title, deep headings, a 40-column table, a 500-line code block, task lists, callouts, wikilinks, a PDF with pages, a scanned PDF, images with text, CRLF and NFD names. It feeds tests, previews and snapshots.
- Tests use a deterministic fake embedder; search quality with the real model is measured by an eval that runs the fixture queries (recall@5), not in CI, where the model isn't available.
- Eval scenarios for each kind of question (answer from a note, find a note, show a table, PDF, image).

### 17. Writing to the vault
- **Tools** (effect `write`, `alwaysAllowable: false`, so the confirmation never offers "Always allow" and a stored grant never applies):
  - `add_to_note(note: String, heading?: String, text: String)`. `note` is a vault path, a note title, or `"daily"`. The text goes at the end of the note, or at the end of the section under `heading` (before the next heading of the same or a higher level). A missing note is created: in the folder `app.json` names for new notes (vault root by default), named from `note` with `.md`; `"daily"` uses `daily-notes.json`'s folder, date format (Moment tokens `YYYY`, `MM`, `DD`, `ddd`, `dddd`, `MMM`, `MMMM`) and template (`{{date}}`, `{{title}}`, `{{time}}` filled in). A missing heading is added at the end. A line starting with `- [ ]` stays a task.
  - `edit_note(path: String, find: String, replace: String)`. `find` must occur exactly once in the note's text (after LF normalization); otherwise nothing is written and the model gets "That text is in the note N times. Quote more of it." or "That text isn't in the note." `replace` may be empty only when `find` is a whole line, so a line can be removed but not part of the note silently cut.
  - `save_to_vault(attachment: String, note: String, heading?: String)`. `attachment` is the id shown in the attachment's untrusted label in this turn's user message; the tool reads its original through `ToolContext.conversationFiles` (decisions 19 and 22), which refuses any id outside this call's files. The file goes into `app.json`'s attachment folder (vault root by default; `./` means next to the note), named from the original file name, `-1`, `-2` when taken, and is embedded in the note as `![[name]]` (or `![](path)` when the vault uses Markdown links) through the same insertion as `add_to_note`.
- **Confirmation** (until the mail rebase: `confirmationSummary`, one string with the exact text, shown by the existing sheet; Siri reads the same string):
  - Summaries are plain text: note names appear without Markdown, and quoted text is shown verbatim, never parsed (it comes from the model and the note).
  - `add_to_note`: "Add to Senhas: “- test: 123”"; a new note: "Create the note test 123 in Inbox with: “…”"; daily: "Add to today's daily note (new, from your template): “…”".
  - `edit_note`: "In Contas mensais, change “- [ ] Unimed - 14” to “- [x] Unimed - 14”". With an empty `replace` the confirmation is destructive: "In Contas mensais, remove the line “- [ ] Unimed - 14”".
  - `save_to_vault`: "Save the original photo IMG_1234.heic (3.1 MB, includes its location) to attachments and add it to Lisbon trip".
  - Until the rebase the buttons are the sheet's Allow / Don’t Allow (Remove for a destructive change); Add / Change / Save arrive with the details card.
  - The untrusted-content reason line shows when the turn read the vault or the web (existing). After the mail rebase these become the details card: target, exact text whole and scrolling, buttons Add / Change / Save.
- **Running:** the tool re-reads the note when it runs, inside one `NSFileCoordinator` write: append-only inserts keep whatever Obsidian changed meanwhile; `edit_note` checks `find` again and writes nothing if it no longer occurs exactly once ("The note changed in Obsidian. Nothing was written."). Writes keep the note's line endings and Unicode form as found. A path outside the vault, a dot-folder, or a non-Markdown target is refused. After a write the engine reindexes that one document, so the next search sees it.
- **SDK:** `GrantedFolder` gains `write(_ path:, transform:)` (coordinated read-modify-write, the closure gets the current data, or `nil` for a new file), `create(_ path:, data:)` (fails if the file exists) and `uniqueName(in:base:extension:)`. Only the plugin's own granted folders; same path rules as reads. `KnowledgeIndex` gains `reindex(sourceID:path:)` for one document.

### 18. Checklists you can tick
- When `search_notes` or `read_note` returns task blocks, the result carries a checklist card (attachment kind `obsidian.checklist`, at most 2 lists of up to 30 tasks, then "Open note"). Each row: a checkbox (`checkmark.square.fill` / `square`), the task text as Markdown, and the note's title above the list. The model is told the user sees the list and can tick it, and to summarize rather than repeat it.
- When the card appears and the vault is connected and allows it, the card re-reads its tasks from the note; a task no longer in the note shows read-only with "No longer in the note". "Allows it" means the vault is connected and the plugin is on; the ChatGPT switch doesn't matter, since a tap involves no model.
- Tapping a row toggles that task in the note immediately, through the plugin's renderer, which holds the vault registry; no model and no confirmation are involved, because the tap is the user's own action on their own note. The write finds the task line by its text and position (the line the card was built from, by hash), flips only `[ ]` ↔ `[x]`, and writes nothing if the line isn't there any more: the row returns to its state and shows "The note changed in Obsidian" under it.
- The whole row is the target, at least 44 pt tall. While a write runs, a small `ProgressView` takes the box's exact frame (no layout shift) and taps are ignored; under Reduce Motion the symbol changes with no effect. Success plays `.sensoryFeedback(.selection)`, failure `.error`.
- VoiceOver: each row is a toggle (`.isToggle`), label the task text, value "done" / "not done", and the system hint; it reads "Rent, toggle, done". A row message ("The note changed in Obsidian", "Couldn't change the note: Can't open Personal") is announced once.
- Other failures (vault can't be opened, note still in iCloud): the box keeps its state and the row says "Couldn't change the note: <reason>".
- In a conversation reopened after the vault was disconnected or the plugin turned off, rows are read-only (no toggle trait), with the footer "Connect Personal in Sources to change this list".
- The model's own `- [ ]` / `- [x]` in an answer use a secondary color and read "<text>, done" / "<text>, not done", so they aren't taken for the card's toggles.

### 19. Originals of chat attachments
- `FileAttachmentStore` keeps the original file next to the prepared copy, under the same protection, and deletes both with the conversation (ADR 0018 amendment). Models only ever get the prepared copy.
- `ToolContext.conversationFiles`: the files the user sent **in this conversation**, by id (name, type, size), visible only to a tool that is not `.read` and always asks. The original's bytes come from a `ConversationFileReading` carried by the `ToolContext` that `approving(_:)` produces (decision 22, S2): it is bound to the conversation and to the ids the approved call listed, and refuses any other id or conversation. Files of another conversation are never reachable. (Superseded: 1.30's `ToolContext.attachments`, current message only, was removed in 1.31.)
- `save_to_vault` writes the original with its metadata, including location; the confirmation says so.

### 20. Review fold-in (2026-12-21)
- **A vault that isn't registered is never sent to the cloud.** `restore()` runs from `AppEnvironment` start (not a view), is retried when protected data becomes available, and logs failures. Until a vault is registered with the engine, the plugin's read and search results for it carry `cloudAllowed: false`.
- **What runs is what was approved.** `AssistantTool` gains an async `confirmation(for:context:) async -> String?` (default: the sync `confirmationSummary`), awaited by the Orchestrator before asking. `ToolContext.approvedSummary` carries the approved text into `run`, with the same name and meaning as `add-mail-plugin`'s, so the rebase merges them. A write tool resolves vault and path once, names the vault in the summary when more than one is connected, rebuilds the summary in `run` and writes only when the two are identical; otherwise "The note changed in Obsidian. Nothing was written." An unknown vault name is refused, never mapped to the first vault. Control characters and bidi overrides in quoted text are shown visibly (`\u{202E}` → "⟨U+202E⟩"), and runs of more than two blank lines are collapsed in the summary only.
- **Attachments** reach a tool only when it `usesAttachments` and is not `alwaysAllowable`.
- **Renderers** are matched by the plugin that produced the attachment, not by kind alone.
- **Checklist rows** render their text without links (`.link` runs stripped).
- **Hidden folders** are refused inside `GrantedFolder.write` and `create`, so a vault setting can't point a write into `.obsidian`. An old-style iCloud placeholder (`.name.md.icloud`) next to a target makes the write throw "still in iCloud" instead of creating an empty note.
- **Disconnect** always revokes the bookmark and removes the vault entry, even when unregistering fails; the index uses `secure_delete` and `wal_checkpoint(TRUNCATE)` after deleting a source, and the owner's database file is deleted when it has no sources left. A failed reconnect rolls back only the new grant.
- **Engine:** `.needsAccess` is kept (a dedicated error, not cancellation); status counts are cached and refreshed when a run ends; the BG task completes once; image preparation runs off the Orchestrator actor; security-scoped access is stopped on the URL it was started on, and the folder is reused across scans.
- **Errors** carry `userMessageKey`s; the cloud switch and Disconnect surface failures in Sources; the protected-files probe reports only a protection error as unavailable and logs others (private).
- **UI:** the note preview's model is created once per opened source; tapping a note in the Sources sheet pushes the preview inside the sheet's `NavigationStack`; the preview's "Can't open" state has Open Sources; "Open in Obsidian" stays visible (iOS 27 deprecates `canOpenURL`), with the link trait, and when Obsidian can't open the note it falls back to opening the file in the Files app (`shareddocuments://` path) before saying it couldn't; vault previews' temporary files are made by the preview model and deleted on dismiss; images decode off the main actor; the PDF view builds its document once.
- **Checklist card:** one `Button` per row whose action ignores taps while writing, `.isToggle` without `.isButton`, the row message in the accessibility value; read-only until the first refresh, with room kept for the footer.
- **Footnote:** shown under the answer it belongs to, with text from the model's state (downloading, failed with Try Again, nothing when ready); still not saved with the conversation.
- **Sources:** a connecting row with a `ProgressView` and Choose disabled meanwhile; errors in the plugin's section with primary text and an orange symbol only; Disconnect and Reindex copy from decision 13 with the vault name; the plugin's display name as the section header; no duplicated EmptyState title.
- **Privacy manifest:** file timestamps also declare 3B52.1 (files the user picked).
- **SDK note (§15)** lists every addition: `ToolAction.openSources` (a new case: plugins switching over `ToolAction` need a `default`), `SourceCitation`, `ToolOutput.wordsOnlyReason`, `isDestructive(for:)`, `usesAttachments`, `progressTitle(for:)`, `confirmation(for:context:)`, `ToolContext.approvedSummary`, source connectors and previewers, and the redefined `KnowledgeSource`.

### 21. Try it, round 2 (2026-12-21): readable confirmations, a Markdown editor, saving photos
What the user hit (conversations 47–49 on the iPhone): the one-line confirmation "In Senhas, change “- Cadeado: …” to “- Cadeado: …, - Outra: 5678-demo”" was hard to read and hid that the model was gluing a new entry onto an existing line, and the user approved it; saving a photo failed twice (the model passed `vault: "Obsidian"` with one vault connected, then the photo was in the previous message); the on-device model cited notes as path links (`[Senhas](Pessoal/Senhas.md)`) that weren't chips; ChatGPT set `block_kind: "paragraph"` (strict schemas make it fill every parameter) and missed a note that is a list; one on-device turn that read an image ended in "Something went wrong".

- **The confirmation becomes a card, from `add-mail-plugin`.** That change (not merged, uncommitted in the main worktree) already has `ToolConfirmation` (title, symbol, action, `ConfirmationDetails`), the editable `ConfirmationForm` with `ConfirmationEdits` reaching the tool as `ToolContext.userEdits`, `ConversationFile`s and the form sheet. This change ports those types and views **unchanged in shape and name**, so the rebase (1.1) meets identical code, and replaces this change's `confirmation(for:) -> String?` with `ToolConfirmation?`. Only what the confirmation needs is ported, nothing of mail itself.
- **Generic additions on top, usable by any tool:**
  - `ConfirmationForm.Field.Kind.markdown`: a Markdown field edited in a **Markdown editor** (`MarkdownEditor` in IBuddyDesignSystem): a monospaced text view with light syntax styling (headings, bold, italic, list and task markers, links, code), a keyboard toolbar that inserts plain Markdown, and a Markdown / Formatted switch whose Formatted view renders with `MarkdownText` (details in the UI review bullet below).
  - `ConfirmationDetails.changes: [ChangeLine]`, a **before/after preview**: each line is context, removed or added, shown in a monospaced block with a leading "−" / "+" and the added or removed line tinted (`IBColor.diffAdded(_:)` / `diffRemoved(_:)`, never color alone), removed lines struck through, at most 3 lines of context, scrolling when long. VoiceOver reads "Added: …", "Removed: …". When the form's Markdown field changes, the preview is recomputed by the tool's `preview(edits:)` (a pure function the tool supplies through `ConfirmationForm.livePreview`, run off the main actor).
- **Vault write confirmations** use them:
  - Title and symbol: "Add to Note" (`text.badge.plus`), "Create Note" (`doc.badge.plus`), "Change Note" (`pencil`), "Remove from Note" (`minus.circle`, action Remove), "Save to Vault" (`square.and.arrow.down`).
  - Fields: Note (title, and the folder when not at the root), Vault (only when more than one is connected), Section (when a heading is given).
  - The preview shows the note's lines around the change as they will be after it, from the current file.
  - The form has one Markdown field: the text to add, the replacement passage, or the new note's text, editable before Add / Change / Create / Save. The tool writes the user's version (`userEdits`), and `approvedSummary` still guards the target.
  - The plain `summary` stays for Siri and for the guard: "Add to Senhas: “- Outra 2: 5678-demo”".
- **Photos and files:** a write tool may use any file the user sent **in this conversation** (`ToolContext.conversationFiles`, as in mail), never another conversation's. The confirmation shows its thumbnail, name, size and "includes its location". `save_to_vault` gains `text` (optional, added with the embed), so "create a note test 123 with this photo" is one call and one confirmation.
- **The vault argument** is ignored when one vault is connected; with several, names match case- and diacritic-insensitively, and "Obsidian" or an empty value means the only or first-connected vault only when one is connected; otherwise the error lists the vaults.
- **Tool guidance:** `edit_note` says "Only changes text that is already in the note. To add a line or an item, use add_to_note"; when `replace` begins with `find` and only adds text, the tool refuses with "To add, use add_to_note." `search_notes`'s `block_kind` gains `any` (the default, and what an empty value means), described as "any unless the user asked for tables or tasks".
- **Citations by path:** the per-turn ledger also maps each cited document's vault path (and an image's path) to its id, so a link whose address is that path, `[Senhas](Pessoal/Senhas.md)`, becomes the note's chip; a path not in the ledger renders as plain text.
- **UI review of decision 21 (folded):**
  - Layout: the review page shows the fields, then the "Changes" section, then the text read-only with "Edit Text". Edit Text pushes a full-height `MarkdownEditor` inside the sheet's `NavigationStack`; the change preview is recomputed when the user comes back. Cancel and the action stay in the navigation bar; the deny button there is always "Cancel". The sheet opens with no field focused. No scrolling editor inside a scrolling form.
  - Actions: `ConfirmationAction` gains `add`, `change`, `create`, `save` (and `remove`, decision 22; additive to the ported type). "Remove from Note" shows no editor, and its Remove is red with `role: .destructive`.
  - Editor: `.body.monospaced()` scaling with Dynamic Type; styling changes weight and color only, never size. `.autocorrectionDisabled()`, so smart quotes and smart dashes are off too and `--` stays `--` (decision 22, U2). VoiceOver label is the field's label ("Text to add"), hint "Markdown". The switch is "Markdown" / "Formatted". The keyboard toolbar scrolls sideways and ends with Done; each insert is one undoable step and leaves the cursor after it; buttons are SF Symbols with spoken names (Heading, Bold, Italic, List, Checkbox, Link, Undo, Redo) for VoiceOver and Voice Control.
  - Formatted view shows links as plain styled text and never opens them; `![[…]]` and remote images show as a placeholder with their name. The Changes section shows control characters and bidi overrides visibly, as the summary does.
  - Changes section: headed "Changes"; lines wrap with "−" / "+" in a leading column, never scrolls sideways; skipped lines show "⋯"; an opaque fill with `Radius.card`, never glass. `IBColor.diffAdded(_:)` / `diffRemoved(_:)` (functions of the color scheme, because the design system is SwiftUI only) keep primary text at 4.5:1 or more in light and dark, and are listed in DESIGN.md and DocC. "Create Note" shows no Changes section. VoiceOver reads unchanged lines without a prefix.
  - Cancel after editing asks "Discard Changes" (destructive) or "Keep Editing".
  - Path citations: the chip shows the note's title and reads "Note: Senhas"; paths with `%20` or `<…>` match; a path that doesn't match shows the link's text, not the path.
  - Each card state (add, create, change, remove, save with a located photo, 200 lines at AX5, dark) gets a `#Preview` and, in Lock in, a snapshot.
- **On-device image follow-up:** when the follow-up `respond` with the images fails, the provider answers once more without the images (text and OCR only) instead of ending with "Something went wrong", and logs the failure.

### 22. Round-2 review fold-in (2026-12-21)
The four reviews of decision 21's code (security, architecture, UI, tests) found the following; each bullet says what changed and why. Task 1.32.
- **S1, an edited approval must still be the approval the user saw.** In the Orchestrator's `.edited` branch, the confirmation is rebuilt with the user's edits and compared with the one shown (`title`, `action`, `symbol`, `isDestructive`, the read-only form field values, and the file ids). Any difference runs nothing and tells the model it no longer matches what the user was shown, so nothing was run (the Orchestrator is generic, so the wording isn't the vault's; a note that moved or vanished already ends as "can't be used"). Why: a tool rebuilt from edits could otherwise write to a note that moved, or turn a non-destructive card into a removal after the user looked at it. `isDestructive` is computed in `askIfNeeded` from the tool and the confirmation's action (`delete` or `remove`), not from the model's arguments alone, and the edit is compared on it; an edit that would turn a change into a removal changes the action, so it is refused. `confirm` keeps mail's `(_:_:reason:in:)` shape with one defaulted parameter, `isDestructive`, so a call written for mail still compiles. Known limit: an edit that only shrinks a replacement below a quarter of its passage isn't refused, since the user typed it and saw its text.
- **S2, the file reader belongs to an approved call.** `ConversationFileReading` moves from `PluginContext` to `ToolContext`, set only on the context `approving(_:)` produces, bound to `context.conversationID` and to the ids in `conversationFiles`; any other id or conversation throws. A read-only tool and `confirmation(for:)` get `nil`. `ConversationFileReading.file(_:in:version:)` takes a `ConversationFileVersion` (`.prepared` or `.original`); `save_to_vault` uses the original. The binding is `ApprovedConversationFiles` (SDK), reached as `ToolContext.fileReader`; the Orchestrator takes the reader as an init parameter and gives it only to a tool that was confirmed. (`ToolContext` is `Hashable`, so the wrapper hashes by conversation and ids.) Why: on `PluginContext` any tool, in any turn, could ask for any file by id.
- **S3, read-only text is shown escaped.** `ConfirmationFormSheet` shows read-only text through the same escaping `ChangesView` uses (control, bidi and zero-width characters as `⟨U+XXXX⟩`), from one shared design-system helper (`IBVisibleText.escaping(_:keepingLineBreaks:)`; ZWJ and ZWNJ stay, so emoji sequences and Persian text aren't broken); the editor keeps the raw text so the user can see and remove them. Why: a model-written `U+202E` could make approved text read differently from what is written.
- **S4/A5/T7, the add refusal judges the model, not the user.** `edit_note` applies "To add, use add_to_note." only to the model's `replace` (the asked arguments), never to the user's edit; it refuses a `replace` that starts with `find` and one that ends with `find` (the reverse case). Why: a user who extends the text in the editor is deciding, and the reverse (`new line` + `find`) was the same glue trick.
- **S5, the ledger resolves paths exactly first.** `IBSourceLedger` looks up the exact path, and falls back to the lowercased match only when exactly one ledger path matches. Why: `A.md` and `a.md` are different notes on a case-sensitive vault.
- **A2, the untrusted reason line is mail's:** `tainted ? .untrustedContent : nil`. The extra `remembered || !allowable` condition is dropped, so the line shows exactly when the turn read untrusted content.
- **A4, a locked phone is not a foreign file.** `StoredConversationFiles` throws `ConversationFileError.unavailable` for protected data unavailable or any read error other than not-found; `ConversationFileError` is a `UserFacingError`. `save_to_vault` tells the model "the file can't be read while the iPhone is locked; try again after unlocking". Why: "not in this conversation" was wrong and made the model give up.
- **A6/A8/A9, smaller shape fixes.** `confirm(_:_ confirmation:reason:in:)` keeps mail's signature and `isDestructive` is computed in `askIfNeeded`; `IntentSupport.named(...)` is reverted to mail's long form with the four new cases in that style; thumbnails are encoded in a `@concurrent` helper that returns `Data`, and `ConfirmationDetails.settingThumbnails(_:)` replaces rebuilding the struct field by field. Why: fewer conflicting hunks at the mail rebase, and no image work on the Orchestrator actor.
- **U1, light syntax styling is real.** The deployment target is iOS 27, so `MarkdownEditor` uses `TextEditor(text: Binding<AttributedString>, selection: Binding<AttributedTextSelection>)` (iOS 26+), SwiftUI only. The pure `MarkdownSyntaxStyler` restyles in `onChange` through `AttributedString.transform(updating:)`, changing only font weight and foreground color from design tokens: headings bold, list and checkbox markers and `#tags` tinted, `**bold**` bold, code in the secondary color, links tinted. The model restyles the whole text, clearing every font and color first, so pasted styles are dropped; an `AttributedTextFormattingDefinition` (`.attributedTextFormattingDefinition`) keeps only the font and color attributes. The public `String` binding is derived from `.characters`, and `MarkdownEditor(text:label:)` is unchanged. Why: decision 21 and DESIGN.md promised it, and the 1.31 deviation ("no syntax coloring") was a limit of the string `TextEditor`, not of the platform.
- **U2, smart quotes and dashes off.** `.autocorrectionDisabled()` on the editor, because UIKit's `.default` smart quote and dash types follow autocorrection. This turns autocorrect off in the editor too (a change from decision 21's "autocorrect stays on"), which is the right trade for Markdown (`--`, `"`, `-` stay as typed). Checked on the device in 2.1.
- **U3, one way out of the long editor.** The pushed editor page shows "Done", which pops to the review page; it shows no Add/Change action and no second Cancel. Approval happens only on the review page, where the Changes recompute on return.
- **U4/U5, undo survives the mode switch.** Undo and redo move into an `@Observable MarkdownEditorModel` owned above the Markdown / Formatted switch, so history and selection survive a switch. Undo and redo put the cursor at the first changed character, not at the end of the text. The history is a pure value (`MarkdownEditHistory`), so it is tested without a view.
- **U6, Changes block contrast.** `ChangesView` fills with a new design-system token, `IBColor.surface(_:)` (an opaque tint of `.secondary`, stronger with Increase Contrast, plus an outline then), instead of `Color(white: 0.95)`, which vanished against the grouped background in light mode and ignored Increase Contrast. `ibSurface` itself is glass and `ChangesView` is never glass, so its Reduce Transparency fallback uses the same token.
- **U7, Done doesn't scroll away.** The keyboard toolbar pins Done after the horizontal scroll view, outside it.
- **U8, the discard dialog hangs off Cancel**, not the `NavigationStack`, with a message: "Nothing will be added to %@." (by action when the note name isn't known).
- **U9, "Remove", not "Delete".** The destructive button for Remove from Note reads "Remove" and keeps the destructive role: it removes a line, it doesn't delete a note. Because `delete` is mail's word for deleting messages, this is a new `ConfirmationAction.remove` (and `ConfirmationButtons.remove`, "Remove" / "Don’t remove", and Siri's "Remove"), destructive like `delete`; `ConfirmationButtons.isDestructive` replaces the `== .delete` checks. It needs a `default:` in exhaustive switches too (decision 15).
- **T1 to T6, tests.** A forged context with a foreign file is refused through `ToolContext`; the ledger is per turn (a citation from the previous turn is absent); `StoredConversationFiles` has its own tests; the "arguments are untouched" check looks at the assistant tool call in `provider.requests.last`; the heading cycle is asserted exactly.
- **D1, a safety decline is a stop, not "something went wrong" (task 1.34).** Apple's on-device model throws a guardrail violation for some requests, such as a photo sent with a note called "Senhas". `SystemModelErrors.map` maps `LanguageModelError.guardrailViolation` and `.refusal` to `ProviderError.declined`, and the Orchestrator turns it into `StopReason.declined`, which offers another available model under the usual data and image rules. No Retry and no fix button: the photo is sent again with every later message, so the same chat is declined each time, and a new chat starts without it. The legacy `LanguageModelSession.GenerationError` is not mapped: the deployment target is iOS 27.

### 23. Final review fold-in (2026-12-21)
The last reviews before archiving found the following. Task 1.35.
- **A1, one reading of a link.** `SourcePath` (`IBuddyCore`) normalizes a path the same way for `NoteCitation.linked` and the ledger: trim, strip `<>`, percent-decode, strip `./` and leading `/`, NFC; `folded` lowercases. A link to `Notes/Caf%C3%A9.md`, an unencoded or decomposed spelling, or a different case now counts as linked.
- **A2/A3/S4, the written name is the previewed name.** `FileTypeSniffer` reads the first bytes (`headLength` 12). `ConversationFile.originalTypeIdentifier` (SDK, optional, default `nil`) is filled by `ConversationTurnRunner` from `AttachmentStore.originalHead(for:length:)`, so `save_to_vault` names the file the same way in the confirmation and in the vault. An unknown `ftyp` brand sniffs to nothing, never to a guessed type.
- **A4, two hints.** `read_note` uses `left_out_hint` for left-out blocks and keeps `hint` for truncation, so a result that is both says both.
- **A5/S3, citations follow the turn, not the stream.** A `ProviderStop` carries `issuedNotes`, and a resumed turn starts with them. At the end of a turn `ChatModel` keeps the cites the answer links plus those its cards open (`NoteCitation.kept`, ids found with `NoteCitation.ids(in:)`), the same set `TurnRecorder` saves, so the Sources list is the same live and after a reload. `citation(for:from:)` searches the item's own turn, so an id from another turn can't open a note.
- **S1, notes about images are untrusted too.** `ToolResultPayload.contentWithoutImages` (not encoded) holds the untrusted content with its notes already inside the wrapper, so dropping the images later can't leave the note text outside it.
- **S2/S6, the declined offer.** A turn that read private notes offers no cloud model, and one with an image in a tool result offers only a model that reads images. Covered by turn-level tests, with an unregistered vault too.
- **S5, writes to an unregistered vault stay on the device.** The three write tools run through `keepingOnDeviceIfUnregistered`, the same rule as the read tools. Known limit: a "can't be confirmed" refusal made while building the confirmation is packaged by the Orchestrator with the generic policy, so it isn't marked on-device; it names no note content.
- **U1/U2, the declined card.** The text is "The on-device model declined this. Apple's safety filter blocks some requests." and, with photos, the same plus "A new chat starts without the photo." With no other model to offer, the card's fix is New Chat (`StopFix.newChat`, `ProviderStopActions.newChat`). When it offers a cloud model, a line under the button says "Sends this conversation, including photos and notes, to ChatGPT (OpenAI)." (the offer's name for any other model).
- **U4/U7/U8.** The footnote buttons put the 44 points inside their label. The checklist spinner is the system's, which grows with the text size by itself and fills the box (a first attempt to scale it by hand doubled it; the largest-size snapshot caught that), and a row being written reads "saving". The "Show whole table/code block" buttons use `.multilineTextAlignment(.leading)`.
- **T3, the protection class is injectable.** `KnowledgeEngine(protect:)` takes the function that applies a file protection class, defaulting to the one that sets it on the iPhone. The test asks for the class on any platform and fails if it is `.complete`, which would stop the index from updating while the phone is locked.
- **T5/T9, Cancel is the dialog's Cancel.** `SourcesModel.cancelConfirmation()` is what the dialog's binding calls when it goes away unanswered; the test drives it against a real `KnowledgeEngine` and checks the index still answers. The not-a-vault test checks what the view needs for Choose Again (`lastAttempt` set, no choices) and that `chooseAgain()` opens the picker.
- **T8, read strings.** `SourceStatusContent.spoken` is "Personal, Indexing 40 of 338 files" (the scenario said "indexing, 40 of …"; the spec now says what VoiceOver reads). The Added and Removed strings are asserted in full.
- **T9, the footnote ends with a period,** as the string always did; the spec text now says so.
- **T10, a test, not a manual line.** Undo across the switch is checked on the model that lives above the switch (the switch itself is view state), the two retrieval scenarios run in the search model test (skipped when the model isn't built), and `SourceRow.semantics(of:)` and `SourcesSheet.tap(on:citation:)` check the note row's trait, arrow and what a tap opens.

### Rebase onto mail (1.1) notes
Read these when rebasing onto `add-mail-plugin`.
- `save_draft` (mail) needs `alwaysAllowable = false`, or conversation files must reach `.write` tools that offer Always allow: files are visible only to a tool that is not `.read` and always asks.
- Mail's own `ConversationFileReader` is deleted. Mail's consumers read `.prepared` bytes through `ToolContext`'s reader (decision 22, S2), not through `PluginContext`.
- The deny label is "Cancel" for every form, so mail's forms change; note it in mail's spec when rebasing.
- Conflicting hunks: `Orchestrator+Tools.swift` (`perform`, `authorize`, `packaged`), `ConversationTurnRunner.files`, the `ToolTurn` initializer, and `ConfirmationDetailCard`'s `changes`.
- The conversation-file reader moved into `ToolContext` (S2): drop mail's reader file and its `PluginContext` member, keep `ConversationFileReading` by name.
- New `ConfirmationAction` cases and `Field.Kind.markdown` need `default:` in exhaustive switches in mail's code.

## Risks / Trade-offs

- **Cold compile and memory on the iPhone are unmeasured** (11–63 s and up to 9 GB during an fp32 compile on the Mac). → One enumerated-shape model compiled once after download, in the background, then reused; Try it measures first compile, later loads and memory on the user's iPhone; words-only while it compiles.
- **fp16 on the CPU degrades silently.** → Self-check against a stored probe vector after every load; fall back to `.cpuAndGPU`, then words-only.
- **The Release download can't be tried before TestFlight.** → Fake asset source in tests; manual check at the first TestFlight build; Debug bundles the model so Try it works.
- **The eval set is small and was written by the spike's agent, which knew the notes** (66 queries; 1 query = 1.5 points). → The fixture eval and Try it on the user's vault; the user reviews the spike's queries.
- **Results and the on-device window.** Five hits average about 1,300 tokens (p95 about 2,100) against a 4,096 window that also holds instructions and schemas. → Existing context-budget truncation of tool results; Try it checks real turns; if needed, fewer hits on the device.
- **The on-device image follow-up throws away part of a response.** → The thrown-away text is never shown or saved; measured in Try it; ChatGPT doesn't need it.
- **A vault edited in Obsidian while indexing.** → Hash per document, coordinated reads, a changed file is picked up on the next pass.
- **A write approved, then the note changes before it runs** (Obsidian on the Mac, iCloud sync). → Appends re-read inside the coordinated write; `edit_note` and checklist taps re-check their exact text and write nothing on mismatch.
- **iCloud conflict copies.** A write while another device edits the same note can make iCloud keep both versions. → Coordinated writes; nothing more IBuddy can do; Obsidian shows the conflict copy.
- **Prompt injection asking for a write.** A note or web page can ask the model to edit another note. → Every model write confirms with the exact text, never Always allow; checklist taps are user actions that the model can't trigger.
- **Originals carry location.** → Kept under the attachment's protection and lifecycle, never sent to a model, saved to the vault only after a confirmation that says it includes the location.
- **Large vaults.** First OCR is slow (3.5 min for 151 images and 25 PDFs). → Cached by file hash, background task, progress in Sources.

## Changes from Try it (2026-12-21)

On the user's iPhone with their vault: the folder picker dropped the chosen folder (decision 13); picking iCloud Drive › Obsidian said "not a vault" (decision 8); every connect failed on a stale protected-data flag (decision 7); note links with `https://` in front opened Safari (decision 11); the download question showed although the model was bundled, and the Sources screen had no model status when not downloaded or loading (decision 13); checklists came back as tables and couldn't be ticked, and the model couldn't create or edit notes (decisions 17 and 18, folded in by the user's decision).

## Migration Plan

No stored data to migrate: nothing used the knowledge skeletons. Attachments sent before this change have no original; `save_to_vault` saves their prepared copy and its confirmation says "(the original isn't kept for older messages)". Merge after `add-mail-plugin`, rebase, take SDK 0.7.0 and ADR 0023. Rollback: disable the Obsidian plugin in Settings (the index is kept until the vault is disconnected); reverting the change removes the Sources screen and the index directory.

## Open Questions

- 768 or 256 dimensions by default: the spike measured them equal within noise; 768 is the default until the fixture eval or Try it says otherwise. Changing it only rebuilds the index.
