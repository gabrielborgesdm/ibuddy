# Design

## Context

See proposal.md for why. What the code has today:

- **Attachments exist only as types.** `InputAttachment` and `ChatMessage.attachments` are in `IBuddyCore/Chat/ChatTypes.swift`; `AttachmentStore` is a protocol skeleton in `IBuddyServices/Stubs/PlannedServices.swift`. Nothing fills them. `AttachmentRecord` in SwiftData V2 holds *tool* cards (`kind` + `payload`), not user input.
- **No provider reads images.** `ProviderCapabilities.supportsVision` exists and is `false` everywhere. `ResponsesMapping` sends each user message as one `input_text` item. The iOS 27 SDK's `FoundationModels` adds `Transcript.ImageAttachment`, `Attachment<ImageAttachmentContent>` and `LanguageModelCapabilities.Capability.vision`; the app targets iOS 26, so this is `if #available(iOS 27, *)`.
- **Routing** (`IBuddyAgent/Routing/ModelRoutingPolicy.swift`) takes a `RoutingConfiguration(mode, defaultProviderID, staysOnDevice)` built per conversation, and stops with a `ProviderStop` + `StopReason` (`unavailable`, `network`, `rateLimited`, `modelNotOffered`, `dataMustStayOnDevice`). `StopReason` lives in IBuddyAgent (`Routing/ProviderStop.swift`); its texts live in Core (`StopMessage` and the Core String Catalog). The ChatGPT model comes from a closure that reads the account's chosen model.
- **The ChatGPT context window is account-wide.** `ChatGPTProvider.capabilities.contextWindowTokens` reads `preferences.chatGPTContextWindow`, which `ChatGPTAccount.syncContextWindow()` copies from the Settings model's list entry. The budget (`Orchestrator+Asking.swift`) reads it from the provider's capabilities.
- **Saving a turn**: `ConversationTurnRunner` saves the user's message (`job.newMessage: String`), sets the title from it with `ConversationTitle.make(from:)`, and rebuilds history from the store. Retry and a stop's offer both resume from the stored messages. `ConversationStore.delete(_:)` and `deleteIfEmpty(_:)` (called from `ConversationScreen.leave()`) delete records only.
- **Platforms**: `Packages/IBuddyKit` builds for iOS 26 and macOS 26 (tests and previews run on the Mac); the app ships on iOS only.
- **The chat UI**: `ChatView` (IBuddyUI) renders `ChatItem`s as `MessageBubble`s; `StreamingText` shows a `ProgressView` before the first token; `MarkdownText` (DesignSystem) wraps MarkdownUI 2.4.1 with `.basic`, throttled to one parse every 50 ms, closing open fences while streaming and neutralising remote images. `TurnEvent.toolStarted/toolFinished` already exist but the UI ignores them. The title is set by `ConversationScreen` in `App/`.
- **Untrusted labelling** is `UntrustedContentWrapper` (Agent), which wraps text in `<untrusted_data source=…>`.

## Goals / Non-Goals

**Goals:**
- One attachment pipeline (pick → prepare → store → assemble → send) that later M4 changes (share extension, intents) and M5 (Knowledge ingest) can reuse without reshaping it.
- No new dependency. Everything is Apple frameworks or small in-house code with tests.
- The restyle lives in the design system so plugin cards and future screens get it for free.

**Non-Goals:**
- Streaming partial extraction results to the model; files are extracted fully (up to limits) before sending.
- Caching provider-side uploads (OpenAI Files API); images go inline each time they're in the request.
- A general document viewer; Quick Look handles previews.

## Decisions

### 1. Module placement (layer rules hold)

| Type | Module | Why there |
|---|---|---|
| `InputAttachment` (extended), `AttachmentKind`, `ExtractionSummary`, `AttachmentLimits`, `MessagePart`, `ImageInput`, `ChatMessage.parts`, `ChatRequest.modelID`, `LLMProvider.capabilities(forModel:)`, the stop texts in `StopMessage` | IBuddyCore | Domain values; Foundation + UniformTypeIdentifiers only |
| `AttachmentStore` impl `FileAttachmentStore` (incl. reading bytes and extracted text back), `ImagePreparer` (ImageIO), `DocumentTextExtractor` (PDFKit, Vision, `OOXMLReader` with Compression) | IBuddyServices | Apple frameworks and file I/O, behind protocols |
| `StopReason.cannotReadImages` and `.tooManyImages`, `ProviderStatus.maxImagesPerMessage`; resolving attachments into parts, labelling, budget, image routing; saving attachments and the conversation's model with a turn | IBuddyAgent (`ProviderStop`, `ContextAssembler`, `ContextBudget`, `ModelRoutingPolicy`, `MessagePolicy`, `ConversationTurnRunner`) | Domain logic, no UI; the only layer that can reach both the store (Services) and the request (Core) |
| `input_image` mapping; on-device image prompt | IBuddyProviders (`ResponsesMapping`, `AppleFoundationModelProvider`) | Provider translation |
| `AttachmentTray`, `AttachmentThumbnail`, `FileChip`, `ThinkingIndicator`, `StreamingMarker`, `AnswerActions`, `CodeBlock`, `IBMarkdownTheme`, `ToolStatusLine`, `AnswerLayout` | IBuddyDesignSystem | Shared visuals; SwiftUI only. Take plain values (title, kind, `Image?`, closures), never Services types |
| `ChatModel` additions, `ComposerAttachmentsModel`, `ModelPickerModel`, `ModelPicker`, Photos/Camera/Files presentation, Quick Look | IBuddyUI | Screens and their `@Observable` models; no Providers import (model names come through `ProviderStatus` from Agent and the ChatGPT account's model list from Services, as `ProviderChoice` in Settings already does) |
| Title menu placement, Info.plist strings, wiring | App | Composition root |

`swift scripts/check-architecture.swift` must stay clean; the Camera wrapper (`UIImagePickerController` via `UIViewControllerRepresentable`) lives in IBuddyUI, which may use UIKit.

**macOS builds of the package.** Everything iOS-only is behind `#if os(iOS)`: the Camera wrapper and its menu row, the Paste Image row (`UIPasteboard.general.hasImages`), and `pasteDestination` on the field. On macOS the add menu offers Photos and Files, so `swift build` and the Mac test run stay green. `toolbarTitleMenu` and `navigationSubtitle` exist on macOS 26 and need no guard. The `.success` haptic in `AnswerActions` uses SwiftUI's `.sensoryFeedback`, as `Composer` already does, which builds on both platforms.

### 2. `InputAttachment` shape (Core, PluginSDK semver: minor)

```swift
public struct InputAttachment {
  id: UUID; filename: String; typeIdentifier: String
  kind: AttachmentKind            // .image | .document
  storagePath: String             // relative to the attachments directory, not an absolute URL
  byteCount: Int
  extractedTextPath: String?      // sidecar .txt for documents
  extraction: ExtractionSummary?  // pages/sheets/slides, characters, usedOCR, isEmpty
}
```

`filename` is the user-visible name and the `source` in the untrusted wrapper. Images with no file name get one by source: "Photo 1", "Photo 2" … from the library (numbered within the draft), "Camera photo", "Pasted image", and a dropped image keeps its file name if it has one. These generated names are localised **once, when the attachment is created**, and saved as-is: they are data from then on, like a file name, and don't change if the device language changes.

An absolute `fileURL` breaks when the app-group container path changes (restore, reinstall). Nothing uses the type yet, so replacing `fileURL` is safe; the PluginSDK re-exports Core, so this is a **minor** bump noted in the SDK changelog (source-breaking only for code that never existed).

**What providers receive: resolved parts, never paths.** Providers may import only Core, so they can't turn a `storagePath` into a file. The request carries the content instead:

```swift
public enum MessagePart: Sendable, Hashable {
  case text(String)
  case image(ImageInput)
}
public struct ImageInput: Sendable, Hashable {
  filename: String
  mediaType: String   // "image/jpeg" or "image/png", as ImagePreparer wrote it
  data: Data
}
```

`ChatMessage.parts: [MessagePart]` is empty for messages loaded from the store and is **excluded from `Codable`** (custom `CodingKeys`), so image bytes are never saved, logged or encoded by accident. When `parts` is non-empty, providers translate `parts` and ignore `content`; when it is empty they use `content` as today. Bytes rather than a URL because both providers can take them: ChatGPT base64-encodes them, and the iOS 27 SDK's `Attachment<ImageAttachmentContent>` has an `init(_ cgImage:orientation:)`, so the on-device provider decodes them with ImageIO. Provider tests then need no files on disk.

**Alternative considered:** a resolved absolute URL in the part. Less memory, but providers would do file I/O, a read could fail mid-turn once the device locks (complete file protection), and golden tests would need fixture files.

### 3. Storage and persistence

- Files go to `<app group>/Library/Application Support/Attachments/<conversationID>/<attachmentID>.<ext>` with `FileProtectionType.complete`, plus `<attachmentID>.txt` for extracted text. Draft attachments live in the same folder from the moment they're prepared; the folder is the unit of deletion.
- **Schema V3** (lightweight from V2): `ConversationRecord.chosenProviderID: String?`, `chosenModelID: String?`, `chosenModelDisplayName: String?` (so the title can still name a model the account no longer lists; falls back to the slug); `MessageRecord.inputAttachments: Data?` (JSON-encoded `[InputAttachment]`), and `MessageRecord.modelID: String?` + `modelDisplayName: String?` on assistant messages (so the answer's label names the model after a relaunch; `providerID` alone can't say "GPT-5"). A JSON column over a new relationship keeps the migration lightweight and matches how `ChatMessage` is already Codable; attachments are never queried individually.
- **Saving with the turn:** `ConversationTurnRunner`'s job carries a `NewUserMessage(text, attachments)` in place of `newMessage: String` (`TurnRunner.send` and `ChatModel.send` change with it). The runner appends the user message with its attachments, so history, Retry and a stop's offer, which all rebuild from the store, get them back. `ConversationHistory.messages(from:)` loads them into `ChatMessage.attachments`.
- **Title of an attachment-only message:** when the first message has no text, `ConversationTitle.make(fromAttachments:)` titles it from its attachments: the first document's name, with "and N more" when there are others ("lease.pdf", "lease.pdf and 2 more"); with images only, "Photo" or "N photos" (pluralised in the String Catalog). Generated names like "Photo 1" are never used as titles.
- **Deleting:** `ConversationStore` gets the `AttachmentStore` injected. `delete(_:)` removes the folder after the records, and `deleteIfEmpty(_:)` does too when it deletes, so a new conversation left with only draft attachments leaves no files. `ConversationScreen.leave()` discards the draft's files for a conversation that is kept.
- **Launch sweep** (`FileAttachmentStore.sweep(keeping:)`, run once at launch before any draft exists): deletes folders with no conversation, **and** files inside a conversation's folder that no saved message references (with their `.txt` sidecars). This covers a crash or force-quit with an unsent draft in an existing conversation.
- **File protection:** `FileProtectionType.complete` stays. Files are read only when a draft is prepared, when a thumbnail or Quick Look is shown (app in the foreground), and once at the start of a turn (§5), so a turn that keeps running after the device locks never opens a file.

**Alternative considered:** storing images as `@Attribute(.externalStorage) Data` in SwiftData. Rejected: Quick Look and FoundationModels want URLs, and file protection is easier to reason about on plain files.

### 4. Preparation

- **Images** (`ImagePreparer`, ImageIO): decode with `CGImageSourceCreateThumbnailAtIndex` (`kCGImageSourceThumbnailMaxPixelSize = 2048`, `CreateThumbnailWithTransform = true` so orientation is baked in), then write JPEG at quality 0.85 (PNG if the source has alpha) with **no properties dictionary copied**, which drops EXIF/GPS/TIFF/IPTC. GIF uses its first frame. HEIC input is fine; output is JPEG/PNG because every provider accepts them.
- **Text formats** (`public.plain-text`, `public.source-code`, Markdown, CSV/TSV, JSON): decode as UTF-8, falling back to the detected encoding (`String(contentsOf:usedEncoding:)`); reject binary content.
- **RTF** (`RTFTextReader`): a small in-house parser that keeps the text and drops control words and groups. `NSAttributedString`'s RTF reader lives in UIKit and AppKit, which the Services layer may not import.
- **PDF**: PDFKit `page.string` per page, joined with `--- Page n ---`. A page with fewer than ~20 characters of text is rendered at 2× and read with Vision `RecognizeTextRequest` (accurate level, language correction on). Stop after 300 pages or 2 M characters and record that in `ExtractionSummary`.
- **DOCX/XLSX/PPTX** (`OOXMLReader`): a minimal ZIP reader (end-of-central-directory → central directory → local headers; stored and deflate entries via `Compression`'s `COMPRESSION_ZLIB` raw-deflate) plus `XMLParser` over `word/document.xml` (paragraphs `w:p`, runs `w:t`, tabs and breaks), `xl/sharedStrings.xml` + `xl/worksheets/sheet*.xml` with `xl/workbook.xml` for sheet names (rows as tab-separated lines, header `## Sheet: <name>`), and `ppt/slides/slide*.xml` in numeric order (`## Slide n`, `a:t` runs). **Guards:** entries capped at 50 MB uncompressed in total, a compression ratio cap of 100:1, no path traversal (names are only looked up, never written), encrypted entries rejected.
  - **Alternative considered:** ZIPFoundation. Rejected to avoid a dependency for ~250 lines we can test with fixtures; an ADR (0018) records the decision and the guards. If the reader proves fragile, switching is a later ADR.
- Extraction runs in a `@concurrent` task per attachment, cancellable when the chip is removed; progress is reported per page/sheet.

### 5. Sending

- **Resolving attachments (once per turn):** at the start of a turn, the budget (below) first decides which messages are kept without reading any file: images count by their fixed estimate, and document text by `ExtractionSummary.characters`. `ContextAssembler` then reads the attachments of the kept messages only, through `AttachmentStore.data(for:)` (image bytes, only when the turn's provider has vision) and `extractedText(for:)`, and fills `ChatMessage.parts`: `.text(userText)`; then per document `.text(UntrustedContentWrapper.wrap(text, source: "attachment: <filename>"))`; then per image `.image(ImageInput)` for a provider with `supportsVision`, or `.text("[image omitted: <filename>]")` for one without; a stored copy that is missing becomes `.text("[attachment no longer available: <filename>]")` and the turn goes on. The resolved parts are kept for the turn's later steps (tool calls; a mid-turn provider change re-maps images to omitted notes, and a smaller window drops more messages, without reading again). The stored message keeps text and attachments separate. Memory: at most 10 images of ≈0.5–1.5 MB in the current message, plus base64 for ChatGPT.
- `MessagePolicy`: a user message with any attachment sets `containsUntrusted = true` for the turn (so the existing confirmation rule applies). `cloudAllowed` stays `true` for user attachments; the turn's existing restriction logic still applies to the whole request (spec `security`).
- **Budget** (`ContextBudget`): images count as a fixed estimate per provider (ChatGPT: 1,100 tokens per 2048-px image at `detail: auto`; on-device: the estimate the system reports via `tokenCount(for:)` when available, else 600). Older messages with their attachments drop together, oldest first. The current message's document text is not "protected" the way the user's typed text is: it is truncated first, split evenly between documents, with `[truncated: N of M characters of <filename> included]` inside the wrapper. The turn records a `TruncationNotice` that `ChatModel` shows under the user message. The notice names the first available, allowed model with a larger window, from the same `ProviderStatus` rows as routing; in a conversation that stays on-device it never names a cloud model, and with no such model it names none. The typed text, the current message's images, the system context and the current turn's tool calls stay protected; the main `context-budget` requirement is modified to say so.
- **The window is the turn's model's window.** `LLMProvider` gains `capabilities(forModel id: String?) -> ProviderCapabilities` with a default implementation returning `capabilities` (additive; Core minor). `ChatGPTProvider` takes `contextWindow: @Sendable (String) -> Int?` keyed by slug and answers from the cached model list, falling back to its existing default. The budget and the image-fit check use `capabilities(forModel: request.modelID)`. `preferences.chatGPTContextWindow`, `syncContextWindow()` and `ChatGPTAccount.contextWindowForTurns` (read by `AppEnvironment`) go away; the account exposes `contextWindow(for slug:)` from its list, and the evals harness (`Evals/…/ChatGPTSetup.swift`) reads it instead of the preference.
- **Images that don't fit (current message):** the current message's images are protected like its typed text, so they can't be trimmed. The Agent computes, per candidate, how many images fit: `(window − system context − tools − a fixed 500-token allowance for typed text − a 1,000-token answer reserve) / image estimate`, floored at 0. It is published as `ProviderStatus.maxImagesPerMessage` (nil when vision is off) for the composer and the title menu. **The number doesn't depend on what is being typed**, so the notice and the menu marks don't flicker while the user types; it changes only when the model, its window or the tools change. At turn time the real check uses the actual typed text; a message so long that the fixed allowance was too small fails the rare way it does today ("context too long"). When the current message has more images than the turn's model fits, the decision is a stop with **`.tooManyImages`**, offering the next allowed vision provider that fits them, or no offer. In the switching mode, `fallbackChain` moves to it. Documents are not part of this check; their text is truncated as above.
- **Images and routing**: `ModelRoutingPolicy.decide` gets `imageCount: Int` (the current user message's images; `> 0` means it needs vision). A candidate without `supportsVision`, or one that can't fit that many images, is skipped for offers, and if it is the turn's provider the decision is a stop with `.cannotReadImages` or `.tooManyImages`, offering the next allowed provider that can. `fallbackChain` moves to it instead. Earlier images sent to a non-vision provider become the text `[image omitted: <filename>]` in assembly; no stop.
- **Routing preview for the composer:** `ModelRoutingPolicy.preview(configuration:, imageCount:) -> RoutingPreview` runs the same decision without sending: `.serves(provider, model)`, `.moves(to: provider, model)` (switching mode), `.stops(reason, offer?)`. The composer's notice, Send's state and the destination note all come from it, so they always match what the turn will do.
- **Both new stop reasons** are cases of `StopReason` in IBuddyAgent (`Routing/ProviderStop.swift`), with tokens `cannotReadImages` and `tooManyImages` and texts in Core's `StopMessage` and String Catalog. Their stop cards offer the provider (or no offer) like other stops. **Retry is not their fix**: the message was saved with its images, and Retry rebuilds from the store, so with the same conversation model it would stop again. A user who switches the conversation's model would get the same result from the card's offer, which already names a model that can take the images. The card has no Retry; the way on is its offer, or a new message (fewer images, or none), which retires the stop to a note as the existing "actions last until the conversation moves on" rule does. The composer prevents the no-offer case (§9), so a no-offer stop happens only when a status changed between composing and the turn (sign-out, model list refresh) or for a turn from an intent.
- **One verb, "take", for the image limit**, everywhere. Final strings (Core and UI catalogs, plural variations for every count):

  | Where | String |
  |---|---|
  | Stop, model can't read images | "%@ can't see images." |
  | Stop, none can | "No model can see images right now." |
  | Stop, too many | "%@ can take up to %lld images in one message." (plural) |
  | Composer, can't read | "%@ can't see images." + action "Switch to %@" |
  | Composer, none can read | "No model can see images right now. Remove the images to send." |
  | Composer, too many | "%1$@ takes up to %2$lld images. Remove %3$lld, or switch to %4$@." (plurals); without a target: "…Remove %3$lld to send." |
  | Composer, no room | "No room for images with %@." (when `maxImagesPerMessage == 0`) |
  | Composer, switching mode | "%@ will answer this message." (§9) |
  | Title menu row mark | "Up to %lld images" (plural), "No room for images" at 0, "Can't see images", "No longer offered" |

- **Existing strings this change makes wrong**, updated in the catalogs: `stop.modelNotOffered %@` ("…Choose another in Settings.") becomes "%@ doesn't offer this model anymore. Choose another model at the top of this conversation, then tap Retry." `provider.unavailable.modelNotOffered` becomes "No longer offered", the same words as the menu mark. `stop.retry.hint` ("Asks the same model again") becomes "Tries again with this conversation's model".
- **ChatGPT**: `.text` parts become `input_text`, `.image` parts `input_image(image_url: "data:<mediaType>;base64,…", detail: "auto")`, in order in the same message. `supportsVision = true`. The model: `ChatRequest.modelID ?? account.chosenModel`; an id not in the cached model list fails with `.modelNotOffered` before sending (existing reason, existing stop card). When OpenAI itself rejects a model as unknown mid-turn, the account refreshes its list and re-selects the Settings default as today, but the conversation's saved model is **not** changed: the turn stops with the same `.modelNotOffered` card, whose text points to the title menu, and Retry then uses whatever the conversation's model is when it is tapped (spec `chatgpt-sign-in`, `model-routing`).
- **On-device**: `if #available(iOS 27, *)`, `supportsVision = model.capabilities.contains(.vision)`, and each `.image` part is decoded with `CGImageSourceCreateWithData` and passed as `Attachment(cgImage)` in the prompt; on iOS 26 `supportsVision = false`. Verify on the Simulator matching the Mac's OS (see memory note on the on-device model in Simulator) and on device.

### 6. Per-conversation model

- `ModelPickerModel` (IBuddyUI) reads `ProviderStatus` rows (Agent/Services) and the ChatGPT model list, and writes `chosenProviderID/chosenModelID` through `ConversationStore`. `RoutingConfiguration.defaultProviderID` becomes `conversation.chosenProviderID ?? preferences.defaultProviderID`, and `TurnRequest` carries `modelID`. A stop's one-turn offer and a switching-mode fallback don't change the conversation's choice; the answer's own label (§7) says who answered. The turn after a one-turn offer, and Retry, use the conversation's model as it is at that moment, so picking another model in the title and tapping Retry answers with the new one.
- **A conversation saves the default when its first message is sent.** If nothing was picked in the title menu, `ConversationTurnRunner` saves the resolved default (`preferences.defaultProviderID ?? on-device`, and for ChatGPT the Settings model) as the conversation's choice on its first turn. From then on, changing the Settings default affects only new conversations, so an existing on-device conversation never moves to OpenAI without the user picking it. Until the first send, an empty new conversation shows the current default. **Conversations from before V3** get the same: on the first launch on V3, a one-time pass (flagged in preferences) saves the current default into every conversation with messages and no choice.
- **Which model a one-turn offer uses.** "Answer with ChatGPT" uses the conversation's saved ChatGPT model when the conversation's provider is ChatGPT, and otherwise the ChatGPT model chosen in Settings. The resumed turn's `TurnRequest.modelID` carries it, and the answer's label names it.
- **A saved model that disappears is never replaced on its own.** Unlike Settings, where `refreshModels` silently selects the default and mentions it, a conversation keeps its saved model id. The title keeps its name from `chosenModelDisplayName`, and `.navigationSubtitle` says "No longer offered" before the user sends anything. The next turn stops with the existing `.modelNotOffered` card (its text now points to the menu at the top, §5); the title menu shows that model as a disabled row with its checkmark and "No longer offered", above the account's models, so the user picks another and taps Retry. A silent swap would change who answers without the user seeing it.
- **The subtitle shows a problem before sending.** When the conversation's model can't serve right now, `.navigationSubtitle` shows the reason instead of where it runs: "Signed out", "No longer offered", "Plan limit reached", "Turned off", in the same words as the menu rows. Otherwise it shows "On this iPhone" or "ChatGPT · OpenAI".
- Intents keep using `preferences.defaultProviderID` (they create new conversations, which then save it on their first turn); the spec says so explicitly.
- **System title menu, not a hand-built one:** `.navigationTitle(modelDisplayName)` ("Apple Intelligence" for the on-device model, the model list's display name for ChatGPT) + `.toolbarTitleMenu { … }` gives the system chevron, glass, hit target and the VoiceOver menu trait; `.navigationSubtitle` (iOS 26) says where it runs: "On this iPhone" or "ChatGPT · OpenAI". Sections: *On this iPhone* (one row, "Apple Intelligence"); *ChatGPT* (display names from the model list, checkmark on the current; beyond 5 models the rest go in a "More models" submenu), with a section footer when the conversation is currently on-device: "Earlier messages and attachments in this conversation will be sent to OpenAI."; then *Provider settings…*. In a stays-on-device conversation cloud rows are disabled with the reason; the menu still opens.
- **Row marks.** A menu row can show one subtitle, so marks follow a precedence, highest first:
  1. the unavailable reason ("Signed out", "Plan limit reached", "Turned off", or the stays-on-device reason): disabled;
  2. "No longer offered" (only the conversation's own saved model): disabled, keeps its checkmark;
  3. "Can't see images" (draft has images, model has no vision): **enabled**; choosing it leads to the composer's notice, not a dead end;
  4. "Up to N images" or "No room for images" (draft has more images than it takes): **enabled**, for the same reason.
  
  VoiceOver reads a row as its name, its mark, and "selected" for the checkmark (the system menu reads the subtitle and the checkmark; the row's label is the display name only, so nothing is read twice).
- **Long names.** The system navigation title can't wrap and truncates a long model name; its accessibility label carries the full display name. Menu rows wrap at accessibility sizes.
- The menu stays **enabled while an answer streams**; the choice applies from the next turn (the running turn keeps its provider). A disabled control with no explanation is worse than a deferred effect.
- **Deliberate difference from ChatGPT:** a new conversation does not inherit the model last picked in another conversation; it starts on the Settings default and keeps it. This keeps "where does my data go" a Settings decision for new conversations, and makes moving an existing conversation to the cloud an explicit choice in that conversation.

### 7. ChatGPT-style layout and motion

- `MessageBubble` stays for the user. Attachments of a user message sit above the bubble, trailing-aligned, as a horizontal strip (no empty bubble when there is no text); thumbnails are decoded at display size with an ImageIO thumbnail and cached, never from the 2048-px file. A missing stored copy shows a "No longer available" placeholder that doesn't open Quick Look.
- Assistant items use `AnswerLayout` (full width, `Spacing.l` inset, no background). Under the **last** answer item of a turn, once the turn has finished or stopped, `AnswerActions` shows: the model label (`.footnote`, `.secondary`, e.g. "On this iPhone" for the on-device model, which the title calls "Apple Intelligence", or "GPT-5"), Copy and Share. Copy and Share take the whole turn's text (all its answer items), not the item it sits under; `ChatModel` groups items by turn. Copy writes markdown (`net.daringfireball.markdown`) and plain text (markdown stripped through `AttributedString(markdown:)`) to the pasteboard, swaps to a checkmark + "Copied" for 1.5 s, plays `.success`, and posts a "Copied" announcement. The clipboard and share actions are closures from IBuddyUI.
- **Who answered:** `ChatModel` records `TurnEvent.providerChanged` (ignored today) and the resumed provider of a stop's offer on the turn, so the label names the model that actually wrote the answer, which can differ from the title. `TurnRecorder` saves the model id and display name on each assistant message (V3, §3), and saved conversations rebuild the label from them, so it survives a relaunch; messages from before V3 fall back to the provider's name.
- **Context menus:** `.contextMenu` on user bubbles (Copy) and on answers (Copy, Share). Answers keep `.textSelection(.enabled)`; the context menu is attached to the answer container, so a long-press on selectable text still selects, and on the padding opens the menu.
- **Indicators, in sequence:** turn starts → `ThinkingIndicator`; `toolStarted` / `confirmationNeeded` → `ToolStatusLine` replaces it; `toolFinished` → back to `ThinkingIndicator`; text arrives → the text, with `StreamingMarker` in its own row **under** the last block, in a slot with the same height as the `AnswerActions` row; finish → the actions replace the marker in that slot, so nothing above moves. (MarkdownUI can't append an inline view; a trailing glyph in the markdown would leak into Copy and VoiceOver.) Both indicators are a 10-pt (`@ScaledMetric`) circle in `.primary`, pulsing 0.4↔1 opacity with `PhaseAnimator` at `Motion.standard`, static with Reduce Motion, and hidden from VoiceOver.
- `ToolStatusLine` text is the tool's `progressTitle ?? "Using <plugin name>…"`, with no prefix ("Checking Reminders…"), or "Waiting for your confirmation" for a confirmation.
- **VoiceOver announcements**, each once per turn: "IBuddy is thinking" at the start, each new tool status, "Waiting for your confirmation", and at the end "IBuddy answered" (or the stop card's or error's title). The streaming text keeps `.updatesFrequently` so words aren't read one by one.
- **Scrolling:** keep `.defaultScrollAnchor(.bottom)` (first layout opens at the latest message) and `.defaultScrollAnchor(.bottom, for: .alignment)` (keyboard and visible-area changes, which fixed the third-party keyboard case), and gate growth with `.defaultScrollAnchor(isAtBottom ? .bottom : nil, for: .sizeChanges)`. `isAtBottom` comes from `onScrollGeometryChange` (within 24 pt of the end). When not at the bottom, streaming or not, `JumpToLatestButton` appears; it scrolls with `ScrollPosition.scrollTo(edge: .bottom)` inside `ibAnimation` (no animation with Reduce Motion). Sending scrolls the new message into view. **Decision:** follow-at-bottom rather than ChatGPT's newer "pin the question to the top": it keeps the tested anchors, and the follow stops as soon as the user scrolls up. Revisit after trying it on device.
- `JumpToLatestButton`: `arrow.down` in a circle drawn with `ibSurface(in: Circle())` (glass, opaque with Reduce Transparency), 44-pt target, label "Jump to latest", centered just above the composer without overlapping its glass. docs/DESIGN.md's Liquid Glass rule is extended to name floating scroll controls next to the composer.

### 8. Markdown theme

`IBMarkdownTheme` (DesignSystem) built on MarkdownUI's `Theme`: body `.body`, headings `.title2/.title3/.headline` with `Spacing.m` above, paragraphs `Spacing.s` apart, inline code with `.body.monospaced()` on `Color.secondary.opacity(0.12)` in `Radius.chip`, block quotes with a leading 3 pt bar in `.secondary`, lists with `Spacing.xs` between items, tables inside a horizontal `ScrollView` with header row `.headline` and hairline separators. `CodeBlock` via `.codeBlock { configuration in … }`: a header with the language (`configuration.language`) and a Copy button (same checkmark, "Copied" and announcement as the answer's Copy), the content in a horizontal `ScrollView` with `.callout.monospaced()`, background `.secondary.opacity(0.08)` in `Radius.card`. The throttle, fence closing and image neutralising stay as they are. No syntax highlighting (needs a dependency).

### 9. Composer

- `Composer` gets an optional `ComposerAttachments` value (like `ComposerDictation`: plain values + closures, so DesignSystem imports no Photos/Services): tray items (display name, kind, size, thumbnail `Image?`, state), the available sources, `onAdd(source)`, `onRemove(id)`, an optional destination note ("Sent to ChatGPT (OpenAI)"), its notice, and a `sendBlockedReason: String?` for Send's state and hint.
- **Placement:** in the one-row layout, **+** (a `plus` symbol, 44-pt target) leads the field row. In the two-row layout (listening, accessibility sizes), **+** leads `controlsRow`. It is disabled while listening or while a dictation model downloads. The field keeps its single place in the view tree, as today.
- **Menu:** Photos (`PhotosPicker`, `maxSelectionCount: 10 - count`), Camera, Files (`fileImporter`, the supported `UTType`s, `allowsMultipleSelection: true`), and on iOS 26 a **Paste Image** row (`PasteButton` for images, shown only when `UIPasteboard.general.hasImages`, which doesn't trigger the paste prompt). On iOS 27, `pasteDestination(for:)` on the field takes pasted images directly. The composer is a `.dropDestination` for images and the supported file types. The `TextField` stays (dictation selection, focus and Writing Tools depend on it).
  - **Camera** is listed only when `UIImagePickerController.isSourceTypeAvailable(.camera)` is true (the Simulator has none), and behind `#if os(iOS)`.
  - **Check first in Build:** a `PasteButton` inside a SwiftUI `Menu` may not render as a menu row or may lose its no-prompt behaviour. Task 6.1 tries it before building on it; the fallback is a `PasteButton` shown in the tray row while the clipboard holds an image.
- **Tray:** a horizontal `ScrollView` above the field; it stays **one row that scrolls sideways at every text size**: thumbnails grow with Dynamic Type up to 80 pt, and at accessibility sizes a chip in the tray is 300 pt wide with its × on the corner, a one-line name (Large Content Viewer on long press) and the size alone or its state on up to two lines (a vertical list capped at three rows was tried first, but at the largest size on an iPhone a thumbnail grew to 140 pt and a chip to 261 pt, and the field went under the keyboard), so with ten items, the notice, the destination note and the keyboard up, the field and Send stay on screen. Each item is one accessibility element ("Photo 1", "PDF, lease.pdf, 2.3 MB", plus "preparing" or "couldn't be read") with a named Remove action; the visible × gets a 44-pt hit area via `contentShape`. Long file names truncate in the middle at default sizes and in the tray; elsewhere at accessibility sizes they wrap. The destination note sits under the tray as a `.caption` `.secondary` line.
- **Destination note** comes from the routing preview (§5), not from the conversation's model: it says "Sent to ChatGPT (OpenAI)" whenever the draft will go to ChatGPT, including when the switching mode will move an on-device conversation's images there, and nothing when the message stays on the device.
- **Notices:** `ComposerNotice` is generalised from `ComposerDictation.Notice` to a small `ComposerNoticeContent` (message, symbol, optional action, dismiss). The dismiss × and the action button each get a 44-pt hit area (the current footnote-size × has none). The notice posts its VoiceOver announcement when it first appears, **after** any picker or sheet has finished dismissing, so the screen change doesn't swallow it. One notice shows at a time, in this order:
  1. a dictation error that stops listening;
  2. **event notices**, about something that just happened: limit reached, unsupported type, file too large, camera access off. Dismissed, or replaced by the next draft change;
  3. **state notices**, about the draft as it stands: can't see images, too many images, no room for images, or the switching-mode note "GPT-5 will answer this message". Shown again when an event notice goes away. A dismissed state notice stays hidden until the image count or the conversation's model changes. "Can't see images" and "too many images" never show together (`maxImagesPerMessage` is nil without vision);
  4. dictation information notices.
- **State notices come from the routing preview:**
  - `.serves`: no notice.
  - `.moves(to:)` (switching mode): "GPT-5 will answer this message." No warning, Send enabled.
  - `.stops(reason, offer)` with an offer: "can't see images" / "takes up to N images" with the action "Switch to GPT-5". Send stays enabled; sending anyway shows the stop card with its one-turn offer.
  - `.stops(reason, nil)`, no model can take the draft: the notice says so, **Send is disabled**, and `sendBlockedReason` gives the hint ("Remove 3 images to send", "Remove the images to send"). This replaces the earlier "send anyway, then remove and Retry" path, which couldn't work.
  - In a conversation that stays on-device, no notice offers a cloud model; with an on-device model that can't see images, Send is disabled the same way.
- **Switching from a notice says what moves.** The notice's "Switch to GPT-5" changes the **conversation's** saved model (the title updates), unlike the stop card's one-turn "Answer with ChatGPT". When it moves an on-device conversation to the cloud, a `confirmationDialog` first says "Earlier messages and attachments in this conversation will be sent to OpenAI.", with "Switch to GPT-5" and Cancel. Switching between cloud models, or to on-device, needs no confirmation.
- **Send** is disabled while any item is preparing or failed, or while `sendBlockedReason` is set. Its VoiceOver hint names why: the file it waits for, the file to remove, or the images to remove. While a state notice with an offer is showing, Send stays enabled and its hint names the problem ("GPT-5 can't see images. Sending will stop.").
- **Missing stored copies** (sent messages): the "No longer available" placeholder has no button trait and reads "Photo 1, no longer available".

## Risks / Trade-offs

- [The ChatGPT plan backend may not accept `input_image` the way the public Responses API does] → First Build task records a real request against the plan (as the M1 spike did) and saves the SSE fixture; if images are refused, ChatGPT declares no vision and the stop/offer paths still hold.
- [On-device vision availability varies by OS, device and Simulator] → Capability read at runtime, never assumed; covered by provider tests with a fake system model.
- [OOXML reader bugs or zip bombs] → Size and ratio caps, fixtures for each format (including a crafted bomb and a traversal name), and extraction runs off the main actor with cancellation.
- [Small on-device window (≈4k tokens) makes documents nearly useless on-device] → Truncation notice names a larger-window model; the picker makes switching one tap.
- [The same window holds only a few images (≈2–3 at the 600-token estimate, once the system context, tools and the fixed allowances are taken out of 4,096 tokens)] → `maxImagesPerMessage` drives a composer warning before sending (Send disabled when no model can take them) and a `.tooManyImages` stop with an offer, instead of the generic "context too long" failure.
- [A fixed 500-token allowance for typed text can be wrong for a very long message] → The real check at turn time uses the actual text; the mismatch only matters for long text with many images, and ends in the existing "context too long" failure. Chosen over recomputing per keystroke, which made the notice flicker.
- [Reading images at turn start costs memory] → Bounded by 10 × 2048-px JPEG/PNG in the current message; older images are read only if the budget keeps their message (the budget decides before any read, §5), and only for a provider with vision.
- [Saving the default on the first turn surprises a user who later changes Settings and expects old conversations to follow] → Every conversation's title shows its model, and switching is one tap; the opposite surprise (old on-device history silently going to OpenAI) is worse.
- [Data URL images inflate request size and cost plan usage] → 2048-px cap, JPEG 0.85; images in older history drop first under budget pressure.
- [The marker under the text is less like ChatGPT's inline cursor] → Chosen so finishing doesn't move the text and nothing leaks into Copy or VoiceOver; reviewed on device by `ui-reviewer`.
- [Gating `.sizeChanges` on `isAtBottom` can flicker around the threshold] → A 24-pt tolerance, the two existing anchors kept, and tried on device with long streaming answers and the keyboard up, before tests.
- [`toolbarTitleMenu` and `navigationSubtitle` render differently across iOS 26 and 27] → Checked on both in Try it; the title stays a plain title if the menu can't be shown.

## Migration Plan

- SwiftData V2 → V3 is lightweight (three optional strings on conversations: provider, model id and model display name; on messages, one optional blob for input attachments and two optional strings for the answering model's id and display name). An untagged test opens a V2 store under V3 with nothing lost.
- On the first launch on V3, a one-time pass saves the current Settings default into existing conversations that have messages and no saved model (§6), and the first launch sweep (§3) runs as on every launch.
- `preferences.chatGPTContextWindow` is no longer read; it is removed with its key, together with `ChatGPTAccount.contextWindowForTurns`. Its other reader, the evals harness's `ChatGPTSetup`, switches to `contextWindow(for:)`.
- No feature flag: the restyle replaces the old layout. Rollback is reverting the change; V3 stores would need the migration kept, so the schema lands in its own commit.
- Info.plist gains `NSCameraUsageDescription` (photo library access uses `PhotosPicker`, which needs no permission string).

## Open Questions

- Exact token estimate for on-device images, if the system doesn't expose a count; start with the 600 estimate and adjust from device measurements. It also sets how many images fit on-device (`maxImagesPerMessage`).
- Whether to keep GIFs animated in thumbnails (first frame for now).

## Follow-ups (not in this change)

- **Say when earlier images were left out.** After a one-turn ChatGPT answer about many photos, the next on-device turn quietly drops those images (no vision, or budget). A short note under the answer ("Earlier images weren't included") would explain a confusing answer. New behaviour, so a later change (ui-reviewer N3).
