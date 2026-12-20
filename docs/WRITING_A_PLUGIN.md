# Writing a plugin

The canonical walk-through is the DocC tutorial **Build your first plugin** in `IBuddyPluginSDK`. It follows the Reminders plugin, whose code is the reference for everything below, and a test keeps the tutorial's code identical to the plugin.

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

This is the Reminders plugin as it ships:

```
Packages/IBuddyPlugins/
├── Sources/IBuddyPluginReminders/
│   ├── RemindersPlugin.swift         // IBuddyPlugin: manifest, tools, renderers
│   ├── ListRemindersTool.swift       // AssistantTool, effect .read
│   ├── AddReminderTool.swift         // AssistantTool, effect .write (asks first)
│   ├── ReminderStore.swift           // protocol over EventKit, so it can be faked
│   ├── EventKitReminderStore.swift   // the real store
│   ├── FakeReminderStore.swift       // in memory, debug builds only, for tests and evals
│   ├── ReminderFormatting.swift      // dates, list names and the JSON the model sees
│   ├── ReminderCard.swift            // ResultRenderer built from design-system components
│   └── Resources/Localizable.xcstrings
└── Tests/IBuddyPluginRemindersTests/
    ├── ListRemindersTests.swift      // tagged .spec("reminders/…")
    ├── AddReminderTests.swift
    ├── PermissionTests.swift         // denied, granted on first use, needs the app
    ├── ReminderCardTests.swift       // snapshots, light and dark
    ├── EventKitStoreDeviceTests.swift // real EventKit, only with IBUDDY_DEVICE_TESTS=1
    └── NoOutboundTrafficTests.swift  // a turn with the plugin sends nothing over the network
```

## Rules

1. **Import only `IBuddyPluginSDK`** (plus Apple frameworks). CI fails otherwise.
2. **Declare everything in the manifest:**
   - `summary`, one line of at most 200 characters, with no line breaks, that says what the plugin's data or actions are. The on-device model opens your plugin by reading it (it becomes the description of the plugin's opener), in any language, so write what the plugin does ("Read your calendar, and add, change and delete events."), not keywords. The SDK refuses a longer or multi-line summary, a name over 40 characters, and control or zero-width characters in either. The tool names `reply` and `open_…` are reserved: the catalog leaves such a tool out;
   - `permissions`, which must have usage strings in `App/Info.plist` (`swift scripts/check-plugin-permissions.swift` checks);
   - `provides` and `requires` for services;
   - `dataPolicy.cloudAllowed`.
3. **Declare each tool's `effect` and `trust` honestly.** Writes go through confirmation automatically. Output that other people can write, such as reminders in a shared list, email, files or web pages, is `.untrusted`.
4. **Put every system API behind a protocol** (`ReminderStore` over `EKEventStore`), so tests use fakes. Ask for a permission inside the tool with `permissions.requireAccess(to:)`, and return what it gives you when access isn't granted.
5. **Render cards with design-system components**, and add snapshot tests in light and dark mode at the default and largest text sizes.
6. **Pass `PluginContract`** (from `IBuddyTestSupport`), and tag a test for every scenario in your plugin's spec.
7. **Use services from other plugins** through `context.service(KnowledgeService.self)`, and keep working (in a reduced form) when the service is missing.

## Registering

Add the plugin to the catalog in `App/AppEnvironment.swift`, which is the only place plugins are listed:

```swift
PluginRegistration(RemindersPlugin.self)
```

 Plugins are compiled into the app, because App Store rule 2.5.2 forbids downloaded code. If you want to add tools without an app release, write an **MCP server** instead (M12).
