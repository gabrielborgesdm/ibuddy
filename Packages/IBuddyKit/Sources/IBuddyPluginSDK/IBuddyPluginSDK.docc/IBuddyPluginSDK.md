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

### What a plugin may use

- ``PluginContext``
- ``PermissionsBroker``
- ``SystemPermission``
