# ``IBuddyPluginSDK``

The contract between IBuddy and its plugins: what a plugin declares, what a tool receives and returns, and how a result becomes a card.

## Overview

A plugin is a Swift type that adds tools to the assistant. It imports this module and nothing else from IBuddy, so the SDK is the only surface that has to stay stable.

A plugin gives IBuddy three things:

- A ``PluginManifest`` that says what it is, what it needs and what data may leave the device.
- ``AssistantTool``s the model can call, each declaring honestly whether it only reads or changes something.
- Optionally, ``ResultRenderer``s that draw a tool's result as a card.

Start with <doc:BuildYourFirstPlugin>, which walks through the Reminders plugin that ships with the app.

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
