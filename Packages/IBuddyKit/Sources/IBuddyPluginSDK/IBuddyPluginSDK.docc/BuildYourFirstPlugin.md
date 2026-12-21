# Build your first plugin

Add a tool to IBuddy by following the Reminders plugin, the reference every new plugin is modelled on.

## Overview

Reminders lets the assistant read the user's reminders and add new ones. It is small enough to read in one sitting and uses every part of the SDK: a manifest, a read tool, a write tool that asks first, a protocol over the system API, and a card.

The code below is copied from the plugin's source, and a test fails if the two drift apart. The first line of each block names the file it comes from.

### Describe the plugin

The manifest is how IBuddy finds, loads and explains your plugin. The `summary` is one line, at most 200 characters, that says what your plugin's data or actions are: the on-device model opens your plugin by reading it, as the description of the plugin's opener, in any language, so write what the plugin reads or does and not an instruction. The name is at most 40 characters, neither has control or zero-width characters, and the tool names `reply` and `open_…` are reserved. The permissions you list must have usage strings in `App/Info.plist`.

```swift
// File: Packages/IBuddyPlugins/Sources/IBuddyPluginReminders/RemindersPlugin.swift
public struct RemindersPlugin: IBuddyPlugin {
    public static let manifest = PluginManifest(
        id: "ibuddy.reminders", name: "Reminders", version: SemanticVersion(1, 0, 0),
        summary: "Read your reminders and to-do lists, including what is due today, and add new ones.",
        category: .productivity,
        permissions: [.reminders], dataPolicy: .unrestricted)
```

### Put the system behind a protocol

Never call a system framework from a tool directly. The plugin talks to a small protocol, so tests use a fake and the real implementation can change without touching the tools.

```swift
// File: Packages/IBuddyPlugins/Sources/IBuddyPluginReminders/ReminderStore.swift
public protocol ReminderStore: Sendable {
    /// The names of the user's reminder lists.
    func listNames() async throws -> [String]
```

### Write a tool that reads

A tool says what it is called, what arguments it takes, and what it does to the world. A tool that only reads has the effect `.read` and runs without asking. Say whether the output is trusted. Reminder titles can be written by other people, for example in a shared list, so this tool's output is `.untrusted`: IBuddy shows it to the model as data, and every change that follows in the turn asks the user first. Ask for the permission inside `run`, and return the result `requireAccess` gives you if access isn't granted: it names the permission for the model and offers the user an "Open Settings" button.

```swift
// File: Packages/IBuddyPlugins/Sources/IBuddyPluginReminders/ListRemindersTool.swift
struct ListRemindersTool: AssistantTool {
    let name = "list_reminders"
    // …
    let effect = ToolEffect.read
    let trust = OutputTrust.untrusted
    // …
    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        if let denied = await permissions.requireAccess(to: .reminders) { return denied }
```

### Write a tool that changes something

Declare `.write` and IBuddy asks the user to confirm before `run` is called, on every surface, including Siri. You only supply the sentence the user is asked to approve, in plain language and including the details that matter.

```swift
// File: Packages/IBuddyPlugins/Sources/IBuddyPluginReminders/AddReminderTool.swift
    let effect = ToolEffect.write
    // …
    func confirmationSummary(for arguments: JSONValue, context: ToolContext) -> String? {
        guard let title = arguments["title"]?.stringValue else { return nil }
```

### Offer the tools and draw the result

The plugin hands IBuddy its tools, and the renderers for the cards those tools attach to their results.

```swift
// File: Packages/IBuddyPlugins/Sources/IBuddyPluginReminders/RemindersPlugin.swift
    public func tools() async -> [any AssistantTool] {
        [
            ListRemindersTool(store: store, permissions: permissions),
            AddReminderTool(store: store, permissions: permissions),
        ]
    }

    public func renderers() -> [any ResultRenderer] { [RemindersRenderer()] }
```

### Register it

Plugins are compiled into the app, and the composition root is the only place they are listed.

```swift
// File: App/AppEnvironment.swift
        var registrations = [
            PluginRegistration(RemindersPlugin.self), PluginRegistration(CalendarPlugin.self),
            PluginRegistration(ObsidianPlugin.self),
        ]
        // …
            registrations: registrations, isEnabled: { preferences.isPluginEnabled($0) },
```

### Test it

Write a test for every scenario in your plugin's spec, tagged with `.spec("<capability>/<scenario>")`. Run the tools against a fake store, check the permission paths with `FakePermissions`, and add a snapshot test for the card in light and dark mode. The `new-plugin` skill scaffolds all of this.
