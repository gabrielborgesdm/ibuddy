# Obsidian plugin

`IBuddyPluginObsidian` lets the assistant search and read an Obsidian vault on the device, shows what it finds, and writes to it when the user asks and confirms the exact text. Searching, reading and indexing never create, change, move or delete a file in the vault. Writing is only done by the three write tools below.

It imports only `IBuddyPluginSDK`. The retrieval engine, the search model and the Sources screen are platform pieces (ADR 0023); this plugin supplies the parts that know Obsidian.

- **Permission:** none from the system. The user chooses the vault folder in Settings › Sources, and the app keeps access to it as a security-scoped bookmark that only this plugin can open.
- **Data policy:** `.unrestricted` for the plugin, and a per-vault switch ("Allow ChatGPT (OpenAI) to read this vault", on by default). A vault whose switch is off keeps every turn that reads it on the device. Everything it returns is untrusted.
- **Tools:**

| Tool | Effect | What it does |
|---|---|---|
| `search_notes` | read | Searches the vault for passages or whole notes, optionally in a folder, a tag, a date range or a kind of block |
| `read_note` | read | Returns a note, a section, a block, or only its tasks or tables, with up to 4 images it shows |
| `add_to_note` | write | Adds text at the end of a note or of a section, makes the note when it doesn't exist (in the vault's new-note folder), or fills today's daily note from the vault's template |
| `edit_note` | write | Replaces one passage of a note, which must be unique; an empty replacement removes a whole line and is confirmed as destructive |
| `save_to_vault` | write | Saves the original of a chat attachment into the vault's attachment folder and links it from a note |

The write tools are `alwaysAllowable = false`: every write asks first, with the exact text, and "Always allow" is never offered. A note read in the same turn doesn't change that. A write checks the note again inside the coordinated write, so a note that changed in Obsidian after the user approved is not overwritten ("The note changed in Obsidian. Nothing was written."). Line endings and a byte-order mark are kept.

`search_notes` and `read_note` return the vault's tasks as a checklist card (`obsidian.checklist`, up to 2 lists of 30 tasks, then "Open note"). A tap on a box flips that one line, found by the hash of its text, through the same coordinated write; if the line changed it writes nothing and says so. The card is read-only when the vault can't be opened.

## What it never does

- It never writes without a confirmation of the exact text, never from a note's own text (a note is untrusted), and never deletes a file or a note. It only removes a whole line the user confirmed.
- It never writes outside the vault, or to `.obsidian/` or other hidden folders.
- A path from the model that resolves outside the vault (`..`, a symlink out) is refused.
- It never loads a remote image from a note.
- It never opens Obsidian by itself.

## Files it reads

Markdown notes, PDFs and Office files (through the platform's extractors), and images (`png`, `jpg`, `jpeg`, `heic`, `gif`, `webp`) by file name, the notes that embed them, the text around the embed and the text read from them. It skips `.obsidian/`, `.trash/` and dot-folders.
