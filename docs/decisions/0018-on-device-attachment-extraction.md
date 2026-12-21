# 0018: Attachments are read on the device, with an in-house OOXML reader

- Status: Accepted
- Date: 2026-12-18
- Change: `rework-chat-experience`

## Context
Chat attachments (images, PDFs, Office files, text) have to reach a model. Two things are not obvious. A file could go to the provider as is (OpenAI's `input_file`), or its text could be read first. And DOCX, XLSX and PPTX are ZIP archives of XML, which Apple's frameworks don't open for us. A file the user attaches is also content someone else may have written, so reading it is a place where a hostile file can do harm.

## Decision
- **Extract on the device, send text.** Every document is turned into text before anything is sent: text formats are decoded, PDFs are read with PDFKit and pages without a text layer with Vision OCR, RTF by a small parser of our own (Services hold no UI framework, and `NSAttributedString`'s RTF import lives in UIKit and AppKit), and Office files by our own reader. Original files never go to a provider. The model gets the same text whether it is on the device or in the cloud, and nothing is read by a server we don't control. Preparing an attachment makes no network request.
- **Images are downscaled and stripped.** ImageIO writes a new JPEG (PNG when there is alpha) of at most 2048 px on its longest side and copies no properties, so location and camera data are gone before the copy is stored or sent.
- **An in-house reader for Office files, no ZIP dependency.** `OOXMLReader` reads the ZIP central directory, inflates stored and deflated entries with Apple's `Compression` framework (raw deflate), and parses the XML parts it needs with `XMLParser`. It is about 250 lines with fixtures for each format, against a new third-party dependency (ZIPFoundation) that [ADR 0006](0006-dependency-policy.md) asks us to avoid when the need is small.
- **Guards against hostile archives.** Names are only looked up, never written to disk, so a `../` name can't escape. The uncompressed total is capped at 50 MB and the ratio at 100:1, so a zip bomb is rejected before it is inflated. Encrypted entries and truncated archives fail with an error the composer shows.
- **Extracted text is untrusted.** It goes to the model wrapped as untrusted data, and a turn with any attachment confirms every side-effecting tool, as the security model requires.
- **Limits.** 25 MB per file and 10 per message. A PDF stops after 300 pages, and a PDF or Office file after 2 million characters of text. A text or RTF file is bounded by the 25 MB limit, and the context budget decides how much of any text reaches the model.

## Consequences
- Documents work offline and cost nothing per use. A scanned PDF is read by the device's recognizer, which is slower than a text layer.
- Layout is lost: tables in a PDF come out as text, and an Office file keeps its sheets, rows and slide order but not its formatting. For "summarize this" and "what does it say about X" that is enough. Questions about formatting are not served.
- The reader supports the three OOXML formats only. Legacy Office binaries (DOC, XLS, PPT) and iWork files are out of scope.
- If the reader proves fragile, replacing it with a library is a later ADR. The `DocumentTextExtractor` protocol hides which one is used.

## Update (2026-12-21, [0023](0023-retrieval-as-platform-service.md))
Text recognition now detects the language itself (`automaticallyDetectsLanguage`) in one shared `SharedOCR`, used by PDF pages without a text layer and by the search index. IBuddy never chooses a recognition language.

## Update (2026-12-21, `add-obsidian-knowledge`): the original of a photo is kept
"Images are downscaled and stripped" still holds for the copy a model receives. The composer now also keeps the photo **as the user sent it** (full resolution, metadata, location) next to the prepared copy, under the same file protection, in the conversation's folder; deleting the conversation, removing the attachment or sweeping deletes both (`InputAttachment.original`). A document's kept copy already is its original.
- Models only ever receive the prepared copy; nothing reads the original except a write tool that the user approved, through the reader on the approved `ToolContext` (`ToolContext.fileReader`), bound to that call's conversation and the files it was shown (`save_to_vault`, whose confirmation says when the original "includes its location").
- A message sent before this change has no original: the tool saves the prepared copy and says so.
