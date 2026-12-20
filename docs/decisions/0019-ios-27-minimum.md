# 0019: iOS 27 and macOS 27 are the minimum

- Status: Accepted
- Date: 2026-12-20
- Change: `add-calendar-plugin`

## Context
Choosing tools by keywords failed on the first real request that wasn't in English, so the change replaces keyword routing with a model that chooses plugins from their summaries (first a separate picker, then plugins as skills, see [0020](0020-plugins-as-skills.md) and [ARCHITECTURE.md](../ARCHITECTURE.md), the tool routing step). Making sure the answer reads the user's data before answering about it needs a way to require a tool call on the on-device model. That is `GenerationOptions.toolCallingMode`, and it exists only from iOS 27.

iOS 27 also brings the calendar schema for App Intents, which lets "Create an event in IBuddy: …" work in one sentence, the typed errors the on-device model now throws (`LanguageModelError`), and the Dynamic Profiles the forced call uses. The app is only on TestFlight internal testing, the owner's iPhone runs iOS 27, and CI already builds with Xcode 27.

## Decision
- **iOS 27 and macOS 27** are the minimum for the app, and macOS 27 for the packages and the evals. `IPHONEOS_DEPLOYMENT_TARGET = 27.0`, `.iOS(.v27)` and `.macOS(.v27)` in the packages.
- **Swift tools version 6.4** for `Packages/IBuddyKit`, `Packages/IBuddyPlugins` and `Evals`, because `.v27` exists only from 6.4.
- **CI and the docs job run on macOS 27**, since a test binary built for macOS 27 launches only there.
- The `@available(iOS 27, *)` and `#available` checks come out. The on-device model's errors are mapped from the iOS 27 API (context too long, rate limited, timeout), and the context size is read from the model instead of assumed.

## Consequences
- Devices still on iOS 26 can't install the app. There are no users outside TestFlight internal testing, so nothing is lost.
- One code path for the on-device model, with no version checks to keep in step.
- Newer APIs can be used directly, such as `Skills` from the utilities package.
- iOS 26 isn't tested again. Anyone who needs it goes back to the commit before this ADR.
