# 0003: Plain Xcode project, logic in local packages, xcconfig signing

- Status: Accepted
- Date: 2026-12-09

## Context
Committed `.xcodeproj` files cause merge conflicts. Generators (XcodeGen, Tuist) avoid them, but they add tooling for contributors.

## Decision
- A **plain committed `IBuddy.xcodeproj`** with folder-synchronized groups, so adding a file doesn't touch the pbxproj. It is bootstrapped once with XcodeGen, and the generator spec is then deleted.
- Almost all code lives in **local Swift packages** (`Packages/IBuddyKit`, `Packages/IBuddyPlugins`), so the project file rarely changes and `swift test` runs without a simulator.
- Signing goes in `Config/Local.xcconfig`, which is gitignored and included from `Base.xcconfig` with `#include?`. Contributors never commit a team ID.

## Consequences
- The pbxproj changes rarely. Contributors only need Xcode.
- App and extension targets must stay thin.
