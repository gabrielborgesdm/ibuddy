# ``IBuddyPluginSDK``

The contract between IBuddy and its plugins: what a plugin declares, what a tool receives and returns, and how a result becomes a card.

## Overview

A plugin is a Swift type that adds tools to the assistant. It imports this module and nothing else from IBuddy, so the SDK is the only surface that has to stay stable.

A plugin gives IBuddy three things:

- A ``PluginManifest`` that says what it is, what it needs and what data may leave the device.
- ``AssistantTool``s the model can call, each declaring honestly whether it only reads or changes something.
- Optionally, ``ResultRenderer``s that draw a tool's result as a card.

Start with <doc:BuildYourFirstPlugin>, which walks through the Reminders plugin that ships with the app.

## What's new

**0.7.0.** Retrieval is a platform service, not a plugin ([ADR 0023](https://github.com/gabrielborgesdm/ibuddy/blob/main/docs/decisions/0023-retrieval-as-platform-service.md)). `KnowledgeService` is removed: nothing shipped used it. ``PluginContext`` gained ``PluginContext/knowledge`` and ``PluginContext/files``, handles bound to your plugin that default to ones that do nothing, so a plugin that ignores them needs no change. ``IBuddyPlugin`` gained ``IBuddyPlugin/sourceConnectors()`` and ``IBuddyPlugin/sourcePreviewers()``, which default to none. A ``KnowledgeSource`` describes your documents as typed blocks, and ``KnowledgeIndex`` registers and searches them. ``ToolOutput`` gained `images` (pictures for a model that can read them), `citations` (notes and files a result links to) and `wordsOnlyReason`; ``AssistantTool`` gained ``AssistantTool/progressTitle(for:)``, and ``ToolAction`` gained `openSources`. A plugin that switches over ``ToolAction`` needs a `default` case. Every tool result of a plugin is now as strict as the strictest source the plugin owns. Writing is additive too, with defaults for a plugin that ignores it: ``GrantedFolder`` can `write` a file as one coordinated read-modify-write, `create` a file that must not exist and pick a `uniqueName`; ``KnowledgeIndex`` can `reindex(sourceID:path:)` one document after a write; ``AssistantTool`` gained `alwaysAllowable` (a tool that must ask every time, never offering "Always allow"), `usesAttachments` and `isDestructive(for:)`, ``ToolContext`` describes the files of the conversation as ``ConversationFile`` values (never their bytes; `originalTypeIdentifier` says what the original's first bytes are, so a tool can name a saved copy the way the confirmation did; a tool reads an original, or the prepared copy, through ``ToolContext/fileReader``, which only a call the user approved has, and which reads only the files that call was shown, in the conversation it runs in), and ``AssistantTool/progressTitle(for:context:)`` can name what a tool is working on. A tool that has to look at something to say exactly what it will do implements the async ``AssistantTool/confirmation(for:context:)``, which returns a ``ToolConfirmation``: a title, a symbol, an action (`add`, `change`, `create`, `save`, `remove`, `delete`, `send` and others; a plugin switching over ``ConfirmationAction`` or a form field's kind needs a `default` case), details, and optionally an editable ``ConfirmationForm`` with text, Markdown, choice and file fields and a before/after preview in ``ConfirmationDetails/changes``. What the user edits reaches the tool as ``ToolContext/userEdits``, apart from the model's arguments, and the tool describes the action again with it; the text the user approved arrives as ``ToolContext/approvedSummary`` when it runs, so it can write only what was approved. A tool that can't finish in the background returns ``ToolOutput`` with `needsApp`. Files of the conversation reach only a tool that always asks. ``FileAccessError`` gained `hidden`: a write into a hidden folder is refused by ``GrantedFolder`` itself, and a write next to an older iCloud placeholder (`.name.md.icloud`) throws `inCloud`. ``FileAccess`` can copy a grant and put it back (`grantBackup(id:)`, `restoreGrant(_:id:)`), so a failed reconnect keeps the source. ``SourceConnector/restore()`` says whether every source was registered, ``SourceConnector`` has a `displayName`, and ``SourcePreview`` can carry a `fileURL` for the Files app. ``SourceConnectionError`` can carry `choices`, which the user taps, and ``SourceConnector`` gained `choose(_:in:replacing:)` to connect one. A plugin targeting 0.6.0 is not loaded by 0.7.0 while the major version is 0.

**0.5.0.** The assistant chooses plugins from their summaries, so a plugin no longer supplies keywords. `RoutingHints` and `PluginManifest.routingHints` are gone: delete them from your manifest. The manifest's `summary` is now also the description of your plugin's opener, the call the on-device model makes to open your plugin's tools, so it must say what your plugin's data or actions are, in one line of at most 200 characters. The `name` is at most 40 characters. Neither may hold a line break or a control or format character (Unicode categories Cc and Cf, so no bidirectional or zero-width characters), or the manifest is invalid. The tool names `reply` and every name that starts with `open_` are reserved for the assistant's own calls: a tool with one is left out, and the app logs an error naming your plugin and the tool. `ProviderCapabilities` gained `supportsForcedToolCalls`, `supportsToolGroups` and two overhead sizes, and `ChatRequest` gained `toolUse` and `toolGroups`. A plugin targeting 0.4.0 is not loaded by 0.5.0 while the major version is 0.

**0.4.0.** Answers can come from a model that searches the web. `ChatEvent` gained two cases: `webSearch(_:)`, when the model starts or finishes a search, and `citation(_:)`, a web page the answer cites, as a `WebCitation` that only holds an http or https address. `ProviderCapabilities` gained `supportsWebSearch`, `ChatRequest` gained `webSearch`, and a `ConfirmationRequest` can carry a `reason`, set to `untrustedContent` when the turn read web results. A plugin that switches over `ChatEvent` needs a `default` case. A plugin targeting 0.3.0 is not loaded by 0.4.0 while the major version is 0.

**0.3.0.** A tool can say what the chat shows while it runs, with the optional ``AssistantTool/progressTitle``. The attachment types in the core module changed shape: `InputAttachment` now has a `kind`, a `storagePath` relative to the attachments directory and a `byteCount` in place of an absolute `fileURL`, and `ChatMessage` gained `parts`. Nothing used `InputAttachment` before, so no plugin is affected. A plugin targeting 0.2.0 is not loaded by 0.3.0 while the major version is 0.

**0.2.0.** `SecretStore` and `HTTPClient` moved down into IBuddy's core module, so providers can use them too. This module re-exports that module, so a plugin that writes `import IBuddyPluginSDK` sees both types as before and needs no change. `HTTPClient` gained `lines(for:)`, which streams a response line by line, with a default that buffers through `send`. A plugin targeting 0.1.0 is not loaded by 0.2.0 while the major version is 0.

## Topics

### Essentials

- <doc:BuildYourFirstPlugin>
- ``IBuddyPlugin``
- ``PluginManifest``
- ``PluginRegistration``

### Tools

- ``AssistantTool``
- ``ToolContext``
- ``ToolOutput``
- ``ToolEffect``
- ``OutputTrust``
- ``JSONSchema``
- ``JSONValue``

### Results

- ``ResultRenderer``
- ``Attachment``

### Knowledge and files

- ``KnowledgeIndex``
- ``KnowledgeSource``
- ``FileAccess``
- ``SourceConnector``
- ``SourcePreviewer``
- ``SearchRequest``
- ``KnowledgeHit``

### What a plugin may use

- ``PluginContext``
- ``PermissionsBroker``
- ``SystemPermission``
