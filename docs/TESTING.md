# Testing

**Specs describe behavior, a person approves it on a device, and tests lock it in.** Every OpenSpec scenario is linked to at least one test, and CI enforces the link. Tests are written after the behavior has been tried, so they prove what was agreed ([ADR 0014](decisions/0014-try-on-device-before-tests.md)).

## Locking in a scenario

0. **Build and try it first.** Implement the change, run only `swift build` and the tests for the code you touched, then try it on the Simulator or iPhone. Start locking in once it works. Behavior nobody can check by hand (security invariants, `cloudAllowed`, translation, parsing) is the exception: write its test during the build.
1. Write or pick a scenario from the OpenSpec change (`openspec/changes/<id>/specs/<capability>/spec.md`):

   ```markdown
   #### Scenario: Untrusted content forces confirmation
   - **WHEN** a tool marked `.untrusted` has returned output in the current turn
   - **AND** the model calls a tool with effect `.externalSend` that the user marked "always allow"
   - **THEN** the confirmation is still shown
   ```

2. **Write the test**, tagged with the scenario:

   ```swift
   @Test(.spec("confirmations/untrusted-content-forces-confirmation"))
   func untrustedContentForcesConfirmation() async throws {
       let presenter = RecordingConfirmationPresenter(answer: .deny)
       let agent = Orchestrator.test(
           provider: MockProvider(script: [.toolCall("read_email"), .toolCall("send_email")]),
           tools: [FakeTool.readEmail(trust: .untrusted), FakeTool.sendEmail(alwaysAllow: true)],
           confirmations: presenter
       )
       _ = try await agent.run("reply to the airline")
       #expect(presenter.requests.map(\.toolName) == ["send_email"])
   }
   ```

3. **Pass.** Run only that test: `scripts/swift-test.sh <package> --filter <TestName>`.
4. **Show it can fail.** Undo the production change (stash it, or comment out the key line), run the test, and see it fail for the right reason. Then restore the change.
5. Repeat for the next scenario, then run the full suite and the gates **once**. Each change's `tasks.md` is grouped as Build, a "Try it" checkpoint, then Lock in.

The scenario id is `<capability>/<slug>`. The slug is the title in lowercase, with each run of other characters replaced by `-`. `SpecTrait.slug(fromTitle:)` and `scripts/check-spec-coverage.swift` use the same rule.

**Bugs:** fix the bug, confirm the fix on the device, then add a regression test that fails without the fix.

## Test pyramid

| Layer | What | Runs |
|---|---|---|
| **Unit** | Pure logic in every module | `scripts/swift-test.sh` on the macOS host. Fast, on every push |
| **Contract** | Reusable suites that **every implementation of a port must pass**: `LLMProviderContract`, `PluginContract`, `KnowledgeSourceContract`, `CapabilityBackendContract` | Defined in `IBuddyTestSupport`; plugin authors run them for free |
| **Integration** | Orchestrator + real plugins + `MockProvider` + in-memory services | `swift test` |
| **HTTP providers** | Recorded request and response fixtures through a `URLProtocol` stub. **No network in CI** | `swift test` |
| **Snapshot / UI** | Design-system components and plugin cards (light and dark mode, default and largest Dynamic Type), an XCUITest smoke test, `performAccessibilityAudit()` | `xcodebuild test` in the Simulator, on the developer's Mac before a change is done. Not in CI, where it took 20 to 30 minutes a run |
| **Evals** | Real-model behavior on scenario files in `Evals/` | Manual or nightly. **Not a CI gate**, because model output varies |

## `IBuddyTestSupport`

This module ships test doubles and contracts, so tests never touch real models, keychains or EventKit:
- **Doubles:** `MockProvider` (scripted text and tool calls), `FakeClock`, `InMemoryKeychain`, `InMemoryStorage`, `FakeEventStore`, `FakePermissions`, fixture builders.
- **Contracts:** each contract is a function that runs a standard set of checks against any implementation, for example `try await LLMProviderContract.verify(MyProvider(...))`.
- **`.spec(_:)` trait:** links a test to an OpenSpec scenario.

## Gates in CI

| Gate | Command | Fails when |
|---|---|---|
| Tests | `scripts/swift-test.sh` (each package) on macOS. Mac snapshots are skipped there, because they depend on the Mac that recorded them | any test fails |
| App build | `xcodebuild build` for the iOS Simulator | the app doesn't compile |
| Spec coverage | `swift scripts/check-spec-coverage.swift` | a scenario in an archived spec, or in a change whose tasks are all checked, has no tagged test. Changes still in progress are reported (`12/111 tagged`) but don't fail, so proposal PRs and partly applied branches stay green |
| Coverage | `scripts/check-coverage.sh 80` | line coverage across Core, PluginSDK, Agent and Services is below 80% |
| Architecture | `swift scripts/check-architecture.swift` | a layer imports something it must not |

Never skip, disable or delete a failing test to get CI green. Fix the code, or fix the spec and its test together.

## Running tests

```bash
scripts/swift-test.sh                                 # IBuddyKit (works with Xcode or Command Line Tools)
scripts/swift-test.sh Packages/IBuddyPlugins          # plugins
scripts/swift-test.sh Packages/IBuddyKit --filter Orchestrator
xcodebuild -project IBuddy.xcodeproj -scheme IBuddy \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3' \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= test
```

> iOS snapshots are named with an `-ios` suffix, so they sit beside the macOS ones. Record them on the pinned simulator (iPhone 18 Pro, iOS 27.3) after reviewing the images.

> Sign ad hoc as above rather than turning signing off. The Keychain test needs the entitlements that only a signed build carries.

## Running the gates before a change is done

`scripts/gate.sh` runs every Definition of Done gate in one go and prints a summary:

```bash
scripts/gate.sh --change <id>      # every gate on the Mac, spec coverage for one change
scripts/gate.sh simulator          # the iOS Simulator gates (ios-kit, app with the full-screen audits): before a release
scripts/gate.sh kit plugins        # only some gates (--list names them; `docc` means every module)
scripts/gate.sh --dry-run          # what would run, and what would be skipped
scripts/gate.sh --force            # ignore the cache, for example before a release
```

Each gate lists the files it depends on. For example, `docc:IBuddyUI` depends on the sources of IBuddyUI and the modules it uses, `app` on the app, its tests and the packages, and `lint` on every `.swift` file. The script hashes the contents of those files, including uncommitted edits, together with the Xcode and Swift version. When a gate passes, its hash is saved in `.build/gate/`. The next run skips the gate while the hash is unchanged, so a fix in `IBuddyUI` doesn't rerun DocC for `IBuddyCore`, and a docs-only edit runs no tests at all. A gate that fails, or whose inputs change while it runs, is not saved. Logs are in `.build/gate/logs/`, and `rm -rf .build/gate` clears the cache.

The package suite runs once on the Mac, inside the coverage gate (`scripts/check-coverage.sh` runs the whole IBuddyKit suite). The Simulator gates aren't in the default run ([ADR 0021](decisions/0021-lighter-lock-in.md)); they default to iPhone 18 Pro on iOS 27.3. Set `IBUDDY_SIMULATOR` to use another destination.

> `scripts/swift-test.sh` exists because `IBuddyTestSupport` is a library that imports Swift Testing. Xcode's toolchain supports this out of the box, but Command Line Tools need extra framework search paths. The script adds them when it detects Command Line Tools.
