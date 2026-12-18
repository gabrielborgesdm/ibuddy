# 0013: Decisions made while building M0

- Status: Accepted
- Date: 2026-12-10

## Context
`add-project-foundation` was built test-first from its design. A few decisions changed or were only settled during the work, and one thing could not be verified where the design assumed it would be.

## Decision
- **Confirmation presenter per turn.** An intent turn confirms through the system UI by carrying its own presenter in the turn request. The design's "switch the shared presenter" stays available (`SurfaceConfirmationPresenter`) for the app, but a shared mutable presenter would send a Siri confirmation to the app's sheet whenever both run at once.
- **Quick-action scenarios are tested through `QuickActionRunner`**, in the agent package, because the intent glue in the app target can't run without a simulator. `AskIBuddyIntent` only builds the confirmation presenter and calls the runner.
- **Permission prompt wait is a task-local** (`PermissionPromptWait`), so the app's broker waits as long as it takes and an intent's turn waits 10 s, with one broker.
- **"Continue in IBuddy" for a permission** carries the permission in the deep link and re-sends the conversation's last user message once the app has been allowed access. The message therefore appears twice in that conversation.
- **A hand-off the system interrupts is saved as `stopped`**, not `needsHandoff`. The app treats both as "can continue".
- **The Evals runner has no YAML dependency.** It reads the small subset scenario files use (ADR 0006: no dependency without a decision).
- **D3 (the bridge to the on-device model's tool calling) is verified on a Mac with Apple Intelligence**, in the Providers tests that run against the real `SystemLanguageModel` and in the Evals runner. It has not been run on an iPhone. The device checklist (tasks 1.1, 1.2, 11.3) must record that result. If iOS behaves differently, the fallback in the design (prompt-level tool calling) applies.

## Consequences
- The 11.3 and 11.4 checks on a device are the remaining proof for Siri, the Action Button, background hand-off and the permission prompt from Siri.
- Snapshot references for iOS (largest text size, screens) and the UI tests (Quick Ask focus, accessibility audit) are written and compile for iOS, but were not run: no iOS Simulator runtime was installed where M0 was built. They must be recorded and run on a machine that has one.

## Changes after the M0 review

- **Quick-action logic lives in `IBuddyAgent/QuickActions/`**, not `App/`. `IntentConfirmationPresenter`, `HandoffCoordinator`, `QuickActionRunner` and `SystemBackgroundTasks` take their system calls as ports (`BackgroundTimeSystem`, `HandoffNotifying`, `AppStateProviding`), which `App/` implements with UIKit and UserNotifications. The logic is then tested on a Mac without a simulator.
- **Background time is tracked per claim**, with no global state. A claim remembers its own identifier, so an expiry ends the right one, even when it fires before `begin` has returned.
- **A permission prompt that ignores cancellation can't hold a turn.** The wait and the prompt race in tasks nothing joins, because EventKit's request doesn't stop when cancelled.
- **Links from outside the app can't ask for a permission prompt.** Only the app's own intents open a conversation with `?access=`.
- **A notification prompt doesn't delay the background claim.** The claim comes first.
- **Untrusted by default for other people's words.** `list_reminders` is `.untrusted`: reminder titles can be written by others, for example in a shared list. After a listing, every change in the turn asks for confirmation, even for a tool the user always allowed.
- **Notifications say nothing about the content.** The handoff notifications have fixed text, and their port (`HandoffNotifying`) has no parameter that could carry the answer or the confirmation summary. The details are shown in the app, once it is open.
- **Ask IBuddy needs an unlocked device** (`authenticationPolicy = .requiresAuthentication`). Lock-screen use would have to be an explicit opt-in.
- **iOS snapshots sit beside the macOS ones**, with an `-ios` suffix in the name, because the two renderings differ. The iOS ones also cover the largest accessibility text size.
- **The Simulator signs ad hoc.** The Keychain test needs the app's entitlements, which a build with signing off doesn't carry.
- **Found by running on the Simulator:** the Settings sheet had no `NavigationStack`, so its rows were disabled and it had no title; the composer's text field had no accessibility label; and the widget extension had no `NSExtension` entry, so the app couldn't install. All three are fixed.
- **Audit findings left to the system:** the accessibility audit is filtered for the keyboard's predictive-text bar, the sheet's Done button, and four stock list rows. All were checked on screen. Everything else, including every control of ours, still fails the audit.
