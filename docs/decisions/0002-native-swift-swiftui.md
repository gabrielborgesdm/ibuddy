# 0002: Native Swift + SwiftUI, iOS 26+

- Status: Accepted
- Date: 2026-12-09

## Context
The core features depend on Swift-only Apple frameworks:
- Foundation Models (the on-device LLM);
- App Intents (Action Button, Siri, Shortcuts, Spotlight);
- Controls (Control Center);
- Widgets and the Share Extension.

A cross-platform framework (React Native, Flutter) would still need all of these written in Swift, plus a bridge to reach them.

## Decision
- Native **Swift 6** (strict concurrency) and **SwiftUI**.
- Minimum **iOS 26**, the first version with Foundation Models. Newer APIs are used behind `if #available`.
- Since 2026-12-20 the minimum is **iOS 27**: see [ADR 0019](0019-ios-27-minimum.md).

## Consequences
- Full access to the platform, with Liquid Glass and accessibility for free.
- iOS only. Android is out of scope.
- Devices without Apple Intelligence need a cloud provider.
