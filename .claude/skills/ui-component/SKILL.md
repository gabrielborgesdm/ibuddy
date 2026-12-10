---
name: ui-component
description: Add or change a SwiftUI component or screen in IBuddy following the design system, Liquid Glass usage rules and the UI quality bar (snapshots, Dynamic Type, dark mode, VoiceOver). Use for any UI work.
---

# UI component / screen

Read `docs/DESIGN.md` first.

1. **Reuse before you build.** Check `IBuddyDesignSystem` for an existing component. Shared or plugin-facing components go in DesignSystem. Screens go in `IBuddyUI`.
2. **Tokens only:** `Spacing`, `Radius`, `Motion`, semantic colors, and Dynamic Type text styles. No literal sizes, colors or fonts.
3. Keep state in an `@Observable` `@MainActor` model injected into the view. The view has no logic or I/O.
4. Use Liquid Glass (`.glassEffect`, `GlassEffectContainer`) only where `DESIGN.md` allows it, with an opaque fallback when Reduce Transparency is on.
5. Accessibility:
   - labels and traits;
   - a sensible reading order;
   - custom actions for complex rows;
   - Reduce Motion handled through `Motion`.
6. Add a `#Preview` using `MockProvider` and fakes, covering the default, loading, empty and error states.
7. **Snapshot tests**: light and dark mode × default and `.accessibility3` text size. A new screen also gets an XCUITest check with `performAccessibilityAudit()`.
8. New tokens or components: document them in `docs/DESIGN.md` and in the DesignSystem DocC catalog.
9. Run: `xcodebuild … test` (snapshots and UI), `swiftlint lint --strict`.
