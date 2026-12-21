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
3. **Declare each tool's `effect` and `trust` honestly.** Writes go through confirmation automatically. A tool that wants a richer card (a title, a symbol, an editable form, a before/after preview) implements `confirmation(for:context:)` and returns a `ToolConfirmation`; what the user edits reaches `run` as `context.userEdits`, and `context.approvedSummary` is the text they approved. Output that other people can write, such as reminders in a shared list, email, files or web pages, is `.untrusted`.
4. **Put every system API behind a protocol** (`ReminderStore` over `EKEventStore`), so tests use fakes. Ask for a permission inside the tool with `permissions.requireAccess(to:)`, and return what it gives you when access isn't granted.
5. **Render cards with design-system components**, and add snapshot tests in light and dark mode at the default and largest text sizes.
6. **Pass `PluginContract`** (from `IBuddyTestSupport`), and tag a test for every scenario in your plugin's spec.
7. **Use services from other plugins** through `context.service(SomeService.self)`, and keep working (in a reduced form) when the service is missing.
8. **Reach files and searchable knowledge only through the context** (see [Knowledge and files](#knowledge-and-files)). A plugin never opens a path of its own or builds its own index.

## Knowledge and files

A plugin that holds a lot of text (notes, mail, documents) doesn't build its own search. It describes what it has, and the platform indexes and searches it ([ARCHITECTURE.md §3.5](ARCHITECTURE.md), [ADR 0023](decisions/0023-retrieval-as-platform-service.md)). The Obsidian plugin (`Packages/IBuddyPlugins/Sources/IBuddyPluginObsidian`) is the worked example.

- **`context.files`** (`FileAccess`) holds the folders the user chose for this plugin, as security-scoped bookmarks. `grantFolder(_:id:)` keeps one, `folder(id:)` opens it, and reads go through `NSFileCoordinator`. A path that leaves the folder (`..`, an absolute path, a symlink that points out) is refused. Another plugin's folders are not visible.
- **`context.knowledge`** (`KnowledgeIndex`) registers your `KnowledgeSource`s and searches them. A source gives the engine `SourceDocument`s made of typed blocks (heading, paragraph, list, table, code, task, quote), with a title, tags and dates, and says what changed since the last index. It also sets `dataPolicy` and `trust`: **every tool result of your plugin is as strict as the strictest source you own**, so a source that must not reach the cloud keeps your results on the device, including a tool that reads files directly.
- **`sourceConnectors()`** returns a `SourceConnector` that Settings › Sources uses to connect a folder, disconnect it, choose it again after access is lost, and register the sources that were connected before at launch (`restore()`). Don't draw your own screen for this.
- **`sourcePreviewers()`** returns a `SourcePreviewer` that builds what opens when the user taps a cited note or file: `SourcePreview.note(blocks:images:scrollTo:)`, `.file(...)`, `.unavailable` or `.accessLost`.
- **Tool results with links and pictures.** Link to a note or file with `ibuddy-source://<key>` in the text and list the same keys in `ToolOutput.citations`; the Agent replaces each key with an opaque id issued for the turn, so the model can't invent a link that opens something. Return up to a few pictures in `ToolOutput.images`: the Agent prepares them (no metadata), counts them in the context budget and sends them only to a model that can read them. Return `wordsOnlyReason` from a search that matched words only, so the chat can say so.
- **Test it** with `TestPluginContext(knowledge:files:)` over a real `KnowledgeEngine` and `BookmarkFileAccess` in a temporary folder (see `VaultFixture` in the Obsidian tests), and the synthetic vault in `Evals/fixtures/vault`. Never use your own files as a fixture.

## Registering

Add the plugin to the catalog in `App/AppEnvironment.swift`, which is the only place plugins are listed:

```swift
PluginRegistration(RemindersPlugin.self)
```

 Plugins are compiled into the app, because App Store rule 2.5.2 forbids downloaded code. If you want to add tools without an app release, write an **MCP server** instead (M12).
