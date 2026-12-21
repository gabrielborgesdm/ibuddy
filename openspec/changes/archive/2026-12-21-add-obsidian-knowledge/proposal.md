# Proposal

## Why

The user keeps their life in an Obsidian vault (trips, money, health, work, study), in several languages, with tables, task lists, PDFs and screenshots. IBuddy can't see any of it. Questions like *"when am I traveling back?"*, *"find the note where I wrote about the lease"* or *"show me the table with the budget"* need a search that finds meaning, not only words, and works in any language without per-language code. The user rejected word lists and language-specific handling anywhere ([ADR 0020](../../../docs/decisions/0020-plugins-as-skills.md), and again for search).

A spike on the user's real vault (2026-12-20, `Spikes/ObsidianRAG/REPORT.md`, 66 frozen queries in several languages) settled the approach:
- EmbeddingGemma 2 (Apache 2.0, 100+ languages) finds the right passage in the top 5 for 88% of queries and the right note for 98%, against 74% for multilingual-e5-small, 61% for keyword search and **24% for Apple's `NLContextualEmbedding`**, which the architecture docs had named as the default.
- Converted to Core ML with 8-bit weights it is 273 MB and loses about one query in 66.
- Keyword search still matters for exact names and codes (100% on those), so it stays at a low weight.
- Searching every chunk is fast enough up to 50,000 chunks (about 6 ms), so no vector index or `sqlite-vec` is needed.

The user also asked that retrieval be **generic and part of the core**, not something only Obsidian can use, because chat attachments, projects, memory and mail need it too. A Knowledge *plugin* ([ADR 0009](../../../docs/decisions/0009-knowledge-as-plugin.md)) can be turned off and reached by any plugin, which breaks both. So retrieval becomes a platform service, and Obsidian is its first source.

Roadmap: this is **M5 + M7 + M8** in one change (`add-file-access`, `add-knowledge-plugin`, `add-obsidian-plugin` and `extend-obsidian-knowledge-and-write`). It advances north-star **#1** (*"Look in my Obsidian notes, when am I traveling back?"*, search by meaning across the vault).

Writing to the vault was planned as a second change, `extend-obsidian-write`. Trying the read-only build on the iPhone (2026-12-21) showed it is half a feature: the user asked it to create a note, add a password to a list and tick a bill, and the model, with no write tool, kept calling `read_note` and gave confusing answers. Checklists showed as tables. The user decided to fold writing into this change.

## What Changes

- **A retrieval service in the platform, not a plugin** (supersedes ADR 0009; new **ADR 0023**).
  - The value types and the `KnowledgeSource`, `KnowledgeIndex` and `Embedder` protocols live in `IBuddyPluginSDK`. The engine (parsing contract, chunking, SQLite index, search) lives in `IBuddyServices`.
  - **BREAKING (SDK 0.7.0):** `KnowledgeService` stops being a `PluginService`. Each plugin gets a scoped handle, `context.knowledge`, that can register, index and search **only that plugin's own sources**. `KnowledgeHit` gains the document, location, block type, scope, data policy, trust and whether meaning-based search was used.
  - A source emits documents made of **typed blocks** (heading, paragraph, list, task, table, code, callout, image, page) with their locations. The engine sizes chunks from them, never splitting a table, list, task list, code block or callout. It starts each chunk with a header built from the document's title, its heading path and the properties the source marks. The engine knows nothing about Obsidian.
  - Search is **vector first with keyword search at a low weight**, combined by reciprocal rank fusion. The keyword side uses SQLite FTS5 with a word tokenizer that ignores accents and a trigram tokenizer that matches parts of words in any script. Results are capped at one hit per document. There is no reranker, and no per-language code anywhere.
  - The index is SQLite in the App Group, protected until the first unlock after a restart, and deleted when its source is disconnected. Indexing is incremental (content hash and modification time), runs in the foreground with progress, and continues in a background processing task. The embedding model never loads in an extension.
  - **When meaning-based search can't run, search still works.** This happens while the model downloads or loads, while the index is being built, or in a Siri turn whose model isn't loaded yet. Search then matches words only, and every result says so.
- **The search model** is EmbeddingGemma 2's text encoder, Core ML, fp16 compute with 8-bit weights (273 MB). It runs on the GPU or the Neural Engine, never fp16 on the CPU alone, which the spike showed degrades silently. Tokenizing uses an in-house Swift byte-level BPE tokenizer keyed on bytes, which matched the reference on all 1,096 test texts.
  - **It downloads on first use** (user decision), through Apple-hosted Background Assets, after the user agrees and never over cellular without asking. In Debug builds installed from Xcode it is bundled from a local build script, so it can be tried before any TestFlight build.
- **An Obsidian plugin** (`IBuddyPluginObsidian`) with five tools, within the on-device limit of 6:
  - `search_notes(query, kind: note | passage, folder?, tag?, dateRange?, blockType?)`, `read`, untrusted: finds passages or whole notes in the vault, its PDFs and Office files, and its images (through their context and the text read from them).
  - `read_note(path, section?, block?, blockType?)`, `read`, untrusted: returns a note, a section, one block, or only its tasks or tables. Embedded vault images come back as images the model can look at.
  - `add_to_note(note | "daily", heading?, text)`, `write`: adds text at the end of a note or of one of its sections, and creates the note (or today's daily note, from the user's template) when it doesn't exist. This covers "add to my notes that I need to…", "create a note saying…" and "add a password called test to my passwords note".
  - `edit_note(path, find, replace)`, `write`: replaces one exact passage that occurs once in the note. It covers ticking a task by voice ("mark Unimed as paid") and correcting a line.
  - `save_to_vault(attachment, note | "daily", heading?)`, `write`: saves a photo or file from the user's message into the vault's attachment folder, as the full-quality original (user decision), and embeds it in a note.
  - Every write asks for confirmation with a card: the note, a before/after preview of its lines, and the text in a Markdown editor the user can change before approving. It is never "Always allowed". The editor and the preview are generic confirmation pieces any tool can use. Writes go through coordinated file access, stay inside the vault, and update the index for that note right away.
- **Checklists you can tick.** A task list from the vault shows as a checklist card under the answer, not as a table. Tapping a box ticks or unticks that task in the note at once: the user's own tap is the approval, and no model is involved. If the note changed in Obsidian in the meantime, nothing is written and the row says so.
- **Connecting a vault.**
  - A new generic **Sources** screen in Settings: "Choose Vault Folder…" opens the system folder picker and the choice is kept as a security-scoped bookmark. The screen shows the source's status (downloading the model, indexing "40 of 338 files", up to date, files still in iCloud, files that couldn't be read, words-only and why), with Reindex and Disconnect.
  - The vault's own settings are read from `.obsidian/` (attachment folder, link style, daily-notes folder and format), with Obsidian's defaults when they're missing.
  - Line endings and Unicode normalization in notes and file names are normalized, which the spike found necessary (142 of 161 notes use CRLF, 15 file names are decomposed).
  - `FileAccess` moves from IBuddyServices to the SDK and is exposed through `PluginContext`, limited to the plugin's own bookmarks.
- **ChatGPT may read the vault by default** (user decision: choosing ChatGPT for a conversation is the consent). Each vault has an "Allow ChatGPT (OpenAI) to read this vault" switch to opt out.
  - When it's off, a ChatGPT turn that needs the vault stops with the existing stop card and offers to answer on the iPhone (ADR 0017).
  - **Policy is enforced per plugin:** a plugin's tool results are as strict as the strictest source it owns. This also covers `read_note`, which reads files directly.
- **Notes as answers' sources.**
  - The model cites a note with a link the tool hands it. The link opens only a hit returned in that turn, so injected text can't fake a citation.
  - Note citations show as chips ("Note: Lisbon trip") and in the Sources list, in a Notes section above Web.
  - Tapping a note opens an in-app preview with "Open in Obsidian" when Obsidian is installed.
  - Note blocks show intact in cards: tables, checklists, code and callouts. Obsidian syntax is converted to standard Markdown, and remote images are never loaded.
  - A link the model writes as `https://ibuddy-source://…` is read as the note link it meant, so it opens the preview instead of the browser.
- **Images from a tool reach the model.**
  - `ToolOutput` gains images, prepared the same way as attachments: at most 2048 px, no metadata, untrusted.
  - ChatGPT gets them in the tool result. The spike showed that the on-device model does **not** see an image a tool returns (0 of 8 runs), so the on-device provider attaches them to a follow-up request in the same session, which worked.
  - A model that can't read images gets the image's text and context instead, and the turn is never moved to another model halfway.
- **Text recognition detects the language itself.** The shared OCR used by chat attachments and the index sets automatic language detection (today `PDFTextReader` doesn't).
- Evals: a synthetic multilingual fixture vault, also used for previews and snapshots, and eval scenarios for each kind of question.

## Capabilities

### New Capabilities
- `knowledge`: the platform retrieval service: sources owned by plugins, typed blocks, chunking, the index and its protection, hybrid search and its words-only mode, the search model and its download, indexing and its status, and the Sources screen.
- `obsidian`: the Obsidian plugin: connecting a vault, reading its settings, normalizing its files, `search_notes` and `read_note`, the write tools and their confirmations, checklists you can tick, note blocks in cards, images, opening notes in Obsidian.

### Modified Capabilities
- `plugin-sdk`: `context.knowledge` (scoped to the plugin's own sources) and `context.files` (the plugin's own bookmarks, with coordinated writes inside them); `KnowledgeService` is no longer a plugin service; a tool result can carry images; a tool can read the current message's attachments; the SDK moves to 0.7.0.
- `security`: a plugin's tool results are as strict as the strictest source it owns; images from tools are re-encoded without metadata and untrusted; the index is protected at rest and deleted with its source; vault writes are confirmed, never always-allowed, coordinated and kept inside the vault; a saved original leaves the app group only after the user approves.
- `providers`: ChatGPT sends tool-result images in the tool output; the on-device provider attaches them to a follow-up request in the same session; a provider without vision gets text only.
- `context-budget`: images and text a tool returns count toward the request's size.
- `model-routing`: images a tool returns never move the turn to another model; a turn whose vault doesn't allow the cloud follows the existing stop-and-offer rule.
- `chat`: notes as sources (chips, the Sources list, the preview), status lines for searching, reading and writing notes, checklists in answers, and a way to download the search model from the words-only footnote.
- `chat-attachments`: text recognition in PDFs detects the language itself; a sent photo or file keeps its original next to the copy the model gets, so it can be saved to the vault at full quality.
- `design-system`: a generic source item for note, file and web sources, a source status row, note block cards, and checkboxes in answers.

## Out of scope

- Deleting, renaming or moving notes, and edits that change more than one exact passage at a time.
- Mail itself. This change ports only `add-mail-plugin`'s confirmation card and editable form (unchanged in shape and name), so vault writes are readable and editable now and the rebase meets identical code.
- The agent-level `search_knowledge` tool across all sources. With one source it would repeat `search_notes`. It arrives with the second source (attachments, projects or folders).
- Other sources on the service: chat attachments over the inline limit, folders, projects (M6), memory, mail.
- Image embeddings. The spike found them promising (11 of 11 image queries when combined with text) but measured only 11 queries, and they need a second 170M-parameter model. Images are found through their text and context.
- A reranker (about 2 s for a gain within noise), and the title, link and recency boosts the spike found harmful.
- Canvas, Bases and Excalidraw files, and plugin syntax such as Dataview queries.
- More than one vault in the UI (the service allows several).
- Measuring on the iPhone before building (user decision): cold Core ML compile (11–63 s on the Mac), memory during compile and the real context window are checked during Try it.

## Impact

- **Code:**
  - IBuddyPluginSDK: knowledge types and protocols, `FileAccess` (reads and coordinated writes), `ToolOutput` images, the current message's attachments in `ToolContext`, `PluginContext`, SDK 0.7.0.
  - IBuddyServices: the engine, the index, the embedder, the tokenizer, model delivery, shared OCR, file access, source status, attachment originals.
  - IBuddyAgent: the policy of owned sources, tool images in requests.
  - IBuddyProviders: tool images for ChatGPT and the on-device model.
  - IBuddyUI: the Sources screen, note citations, the preview sheet.
  - IBuddyDesignSystem: the source item, status row and block card.
  - A new `IBuddyPluginObsidian` target.
  - App: the composition root, `Info.plist` (background processing, `LSApplicationQueriesSchemes` for `obsidian`, the Background Assets configuration).
- **Dependencies:** no new package. The EmbeddingGemma 2 weights (Apache 2.0) are a new third-party artifact, approved in **ADR 0023** together with the move to a platform service and the download. Its licence notice ships with the app. ADR 0006's approval of `sqlite-vec` is withdrawn (not needed).
- **Ordering:** `add-mail-plugin` merges first; it takes ADR 0022 and SDK 0.6.0. This change rebases on it.
- **Docs:**
  - ADR 0023, with ADR 0009 marked superseded.
  - `docs/ARCHITECTURE.md` §3.5 and the lines that name the Knowledge plugin, `NLContextualEmbedding` and `sqlite-vec`.
  - `docs/SECURITY_MODEL.md` (owned-source policy, the index at rest, tool images, vault writes, originals leaving the app group).
  - ADR 0018 amendment: chat attachments keep the original next to the prepared copy.
  - `docs/WRITING_A_PLUGIN.md` (`context.knowledge`, `context.files`).
  - `docs/DESIGN.md`, `docs/plugins/obsidian.md` and `docs/ROADMAP.md`.
