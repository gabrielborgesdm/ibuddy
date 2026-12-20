---
name: new-plugin
description: Scaffold a new native IBuddy plugin (target, manifest, tools, card renderer, contract + snapshot tests, catalog entry, Info.plist keys, docs). Use when the user wants to add a plugin or connector.
---

# New plugin

Read `docs/WRITING_A_PLUGIN.md` and the Reminders reference plugin (`Packages/IBuddyPlugins/Sources/IBuddyPluginReminders`) first, and copy their structure.

## Ask (if not given)
- Plugin name and id (for example `obsidian`, which gives the target `IBuddyPluginObsidian`).
- The tools: name, effect (`.read`, `.write`, `.externalSend` or `.destructive`) and trust (`.trusted` or `.untrusted`) for each.
- The system permissions it needs, and whether it `provides` or `requires` a service or capability.
- Whether its data may go to cloud models (`cloudAllowed`).

## Steps
1. **The OpenSpec change comes first.** If there is no change for this plugin, run `/openspec-propose add-<id>-plugin` with a `<id>` spec: one requirement per tool, and scenarios for the success path, the permission being denied, and confirmation (for tools with an effect other than `.read`).
2. In `Packages/IBuddyPlugins/Package.swift`, add the `IBuddyPlugin<Name>` target (depending only on `IBuddyPluginSDK`) and its test target (depending also on `IBuddyTestSupport`).
3. Create:
   - `<Name>Plugin.swift` with the manifest: `summary` (one line, at most 200 characters, saying what the plugin's data or actions are; it becomes the description of the plugin's opener, so it is what gets the plugin opened; the name is at most 40 characters; the tool names `reply` and `open_…` are reserved), `permissions`, `provides`/`requires`, `dataPolicy`, `sdkVersion`;
   - one file per tool under `Tools/`;
   - a protocol over every system API (`<Thing>Store`), with the live implementation in the plugin and a fake in its tests;
   - `<Name>Card.swift`, built only from `IBuddyDesignSystem` components.
4. Build the plugin and let the person try it on a device. After they approve, lock it in with the `tdd-scenario` skill:
   - `PluginContract.verify(...)`;
   - the tool tests, tagged with `.spec`;
   - snapshot tests for the card (light and dark mode, default and largest Dynamic Type).
5. Register the plugin in `App/AppEnvironment.swift` (`makeCatalog`), and add any `Info.plist` usage strings.
6. Add a `docs/plugins/<id>.md` stub: what it does, permissions, data policy, tools.
7. Run: `scripts/swift-test.sh Packages/IBuddyPlugins`, `swift scripts/check-architecture.swift`, `swift scripts/check-plugin-permissions.swift`, `swift scripts/check-spec-coverage.swift`.
8. Report the files you created and the result of each check.
