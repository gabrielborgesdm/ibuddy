# CLAUDE.md

Read **[AGENTS.md](AGENTS.md)** first. It is the source of truth for commands, layer rules, the spec-first workflow, and the "never do" list.

Quick reminders for Claude Code:

- Feature work starts with an OpenSpec change (`/openspec-propose`). Stop after proposing. Apply it with `/openspec-apply-change` only when asked.
- **The person tries it on a device before any tests.** Build first, install on the Simulator or iPhone, list what to try, then **stop and wait**. Only after they say it works, lock it in with the `tdd-scenario` skill. Bug fixes work the same way: fix, they confirm, then add the regression test.
- While iterating, run `swift build` and only the targeted tests (`scripts/swift-test.sh <package> --filter <Name>`). Run the gates once, at the end, with `scripts/gate.sh --change <id>`, before saying a change is done. It skips gates whose inputs haven't changed since they last passed, so rerunning it after a fix only repeats what the fix can affect.
- Use the repo skills (`new-plugin`, `new-provider`, `new-capability-backend`, `ui-component`) instead of hand-scaffolding.
- Before archiving a change, get it reviewed by the `swift-architect`, `security-reviewer` and `test-reviewer` agents, plus `ui-reviewer` when it has UI. A proposal with UI also gets a `ui-reviewer` pass before Build.
- Commits follow Conventional Commits. Do not add `Co-authored-by` or "Generated with" attribution lines.
- Run tests through `scripts/swift-test.sh`, which also works when only Command Line Tools are installed.

## Debugging conversations on a device

Every conversation is saved in a SwiftData store in the app group: `Library/Application Support/IBuddy.store` in `group.$(BUNDLE_ID_PREFIX).ibuddy` (see `Config/Local.xcconfig` for the prefix). `os_log` output is redacted as private, so the store is the place to read what was said. Copy it off a connected iPhone, together with its `-wal` and `-shm` files, into the scratchpad, never into the repo:

```sh
for f in IBuddy.store IBuddy.store-wal IBuddy.store-shm; do
  xcrun devicectl device copy from --device <UDID from `xcrun devicectl list devices`> \
    --domain-type appGroupDataContainer --domain-identifier group.<prefix>.ibuddy \
    --source "Library/Application Support/$f" --destination "<scratchpad>/$f"
done
sqlite3 -header "<scratchpad>/IBuddy.store" \
  "select ZCONVERSATION, ZSEQUENCE, ZROLE, ZSTATUS, ZPROVIDERID, ZTOOLNAME, ZCONTENT from ZMESSAGERECORD order by ZCONVERSATION, ZSEQUENCE;"
```

The store holds each message as it was saved, but not the exact request the provider sent to the model. For the on-device model, that request is built by `AppleFoundationModelProvider.render`. The Apple model also runs on this Mac, so a conversation can be replayed with a small `FoundationModels` script.
