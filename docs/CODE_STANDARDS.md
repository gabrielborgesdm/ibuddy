# Code standards

Tools enforce these rules wherever possible. The tool that enforces each rule is shown in brackets.

## Formatting [`swift format`, pre-commit]

- Config: [`.swift-format`](../.swift-format). Lines are at most 120 characters, indentation is 4 spaces, and imports are ordered.
- Never hand-format. Run `swift format --in-place --recursive Packages App`.

## Naming

- Follow the [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/): clear at the point of use, no abbreviations, and methods named for what they do (`fetchReminders(in:)`, not `getRem()`).
- Protocol names describe a capability (`LLMProvider`, `KnowledgeSource`). Test doubles use a prefix: `MockProvider`, `FakeEventStore`, `InMemoryKeychain`.
- One primary type per file, and the file is named after it.
- No `Utils.swift`, `Helpers.swift` or `Manager` grab-bags. Name things after what they are responsible for.

## Architecture [SwiftPM + `scripts/check-architecture.swift`]

- Follow the layer rules in [AGENTS.md](../AGENTS.md#layer-rules-enforced-by-swiftpm-and-scriptscheck-architectureswift).
- Pass dependencies in through **initializers**. Views receive them through `Environment`. `App/AppEnvironment.swift` is the only place that builds the object graph.
- **No singletons and no global mutable state.** Apple's own singletons (`EKEventStore`, `CLLocationManager`, `FileManager.default` when it's used for I/O) sit behind a protocol in Services, so they can be faked.

## SwiftUI

- Views are thin. State lives in `@Observable` models (`@MainActor`), and models talk to the Agent and Services through protocols.
- `@State` is `private`. Every view has a `#Preview` driven by `MockProvider` and fakes.
- Use design-system components and tokens. No literal colors, font sizes or paddings in feature code [`docs/DESIGN.md`].

## Concurrency [Swift 6 strict mode]

- Shared mutable state lives in an `actor`. Public types are `Sendable`.
- `@unchecked Sendable` and `nonisolated(unsafe)` need a `// SAFETY:` comment explaining why they are safe [SwiftLint custom rule], and a reviewer's sign-off.
- Use structured concurrency. Use `Task {}` only at UI or intent boundaries, and keep a handle so you can cancel it. Respect `Task.isCancelled` in loops and streams.
- Never block: no semaphores or `DispatchGroup.wait` in async code.

## Errors

- Each module has typed errors (`ProviderError`, `ToolError`, `PluginError`, …), each with a `userMessageKey` for localization.
- Use `throws` for failures. Return an optional only when "nothing found" is a normal outcome.
- No `try!`, `as!` or force unwraps outside tests [SwiftLint: error]. `fatalError` is allowed only for programmer errors, and it must have a message.

## Logging

- Use `os.Logger(subsystem: "app.ibuddy", category: "<Module>")`. **No `print`** [SwiftLint custom rule].
- Interpolate user content and secrets with `privacy: .private` (the default for strings). Secrets are never logged, not even privately.

## Networking and storage

- **No `URLSession.shared`.** Inject `HTTPClient` from Services, which redacts headers and can be stubbed [SwiftLint custom rule].
- **No `UserDefaults.standard`.** Use `UserPreferences`, which is backed by the App Group [SwiftLint custom rule].
- Secrets only go in `KeychainSecretStore`.

## Documentation [DocC, warnings as errors]

- Every `public` declaration in Core, PluginSDK and DesignSystem has a `///` doc comment. It opens with a one-line summary, and adds a code example when the usage isn't obvious.
- Module-level concepts go in the module's DocC catalog (`Sources/<Module>/<Module>.docc`).

## Strings and accessibility

- All user-facing text goes in `Localizable.xcstrings`. No hard-coded UI strings.
- Every interactive element has an accessibility label. Use Dynamic Type text styles only [snapshot tests at the largest size].

## Commits and PRs

- [Conventional Commits](https://www.conventionalcommits.org/) [lefthook `commit-msg`].
- PRs should be small, with one OpenSpec change each where possible, and squash-merged.

## Lint config

[`.swiftlint.yml`](../.swiftlint.yml) gives the reason for each non-default rule. To change a rule, open a PR that edits the config and this doc together.
