# Writing a plugin

> **Status:** the SDK lands with `add-project-foundation` (M0). This guide describes the contract. Its code samples will be replaced with the Reminders reference plugin once it exists. The DocC tutorial *"Build your first plugin"* in `IBuddyPluginSDK` will be the canonical version.

## Fastest path

Run the **`new-plugin`** skill in Claude Code. It scaffolds:
- the plugin target in `Packages/IBuddyPlugins`;
- a manifest;
- a test file that runs `PluginContract`;
- a snapshot test for the plugin's card;
- the `PluginCatalog` entry;
- any `Info.plist` usage strings;
- a docs stub.

## Anatomy

```
Packages/IBuddyPlugins/
├── Sources/IBuddyPluginReminders/
│   ├── RemindersPlugin.swift        // IBuddyPlugin: manifest + tools + renderers
│   ├── Tools/ListRemindersTool.swift // AssistantTool, effect .read
│   ├── Tools/AddReminderTool.swift   // AssistantTool, effect .write (confirmation)
│   ├── ReminderStore.swift           // protocol over EventKit, so it can be faked
│   └── ReminderCard.swift            // ResultRenderer built from design-system components
└── Tests/IBuddyPluginRemindersTests/
    ├── RemindersContractTests.swift  // PluginContract.verify(...)
    ├── ToolTests.swift               // tagged .spec("reminders/…")
    └── ReminderCardSnapshotTests.swift
```

## Rules

1. **Import only `IBuddyPluginSDK`** (plus Apple frameworks). CI fails otherwise.
2. **Declare everything in the manifest:**
   - `routingHints`, so the agent can find your plugin;
   - `permissions`, which must have usage strings in `App/Info.plist`;
   - `provides` and `requires` for services;
   - `dataPolicy.cloudAllowed`.
3. **Declare each tool's `effect` and `trust` honestly.** Writes go through confirmation automatically.
4. **Put every system API behind a protocol** (`ReminderStore` over `EKEventStore`), so tests use fakes.
5. **Render cards with design-system components**, and add snapshot tests in light and dark mode at the default and largest text sizes.
6. **Pass `PluginContract`**, and tag a test for every scenario in your plugin's spec.
7. **Use services from other plugins** through `context.service(KnowledgeService.self)`, and keep working (in a reduced form) when the service is missing.

## Registering

Add the plugin to `App/PluginCatalog.swift`, which is the only place plugins are listed. Plugins are compiled into the app, because App Store rule 2.5.2 forbids downloaded code. If you want to add tools without an app release, write an **MCP server** instead (M12).
