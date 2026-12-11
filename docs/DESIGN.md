# Design

## Approach: native first

The standard for iOS UI is **SwiftUI following Apple's [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)**. When the app is built with the iOS 26 SDK, system controls (navigation bars, tab bars, sheets, toolbars, buttons) get **Liquid Glass** automatically.

**We don't use third-party UI kits.** They look off-platform and fall behind every iOS release. We polish with first-party APIs, and we keep a small in-house design system for the parts Apple doesn't provide: chat bubbles, the composer and result cards.

## `IBuddyDesignSystem`

### Tokens

| Token | Rule |
|---|---|
| Spacing | `Spacing.xs/s/m/l/xl` (4/8/12/16/24 pt). No literal paddings in feature code |
| Radii | `Radius.card`, `Radius.bubble`, `Radius.chip` |
| Color | System semantic colors (`.primary`, `.secondary`, `.background`…) plus **one** brand tint. No literal colors |
| Typography | **Dynamic Type text styles only** (`.body`, `.callout`, `.headline`…). No fixed point sizes |
| Motion | `Motion.standard/quick/emphasized`, which fall back to no motion when Reduce Motion is on. Use `ibAnimation(_:value:)` |
| Surfaces | `ibSurface(in:)` draws Liquid Glass, or an opaque fill when Reduce Transparency is on |

### Components

`MessageBubble`, `StreamingText`, `MarkdownText`, `Composer` (attachment chips, stop/send morph), `IBCard`, `IBListRow`, `ConfirmationCard`, `EmptyState`. `CitationChip` and `ProviderBadge` arrive with the milestones that need them (M1 and M5).

Plugins **must** build their result cards from these components. The SDK re-exports the design system, so a plugin's card looks like the rest of the app.

### Liquid Glass

- Use `.glassEffect()` and `GlassEffectContainer` for the **composer** and the **Quick Ask panel**. Other surfaces use standard materials.
- Respect **Reduce Transparency**: fall back to an opaque material.
- Don't stack glass on glass, and keep text on glass legible (check contrast in snapshots).

### Platform polish

- SF Symbols with `symbolEffect` animations.
- `sensoryFeedback` haptics for send, tool completion and confirmation.
- `matchedGeometryEffect` and `PhaseAnimator` for streaming and card reveals.
- System Writing Tools in the composer.

## Markdown output

Model output is markdown, and SwiftUI `Text` can't render block elements (lists, code blocks, tables). We use **MarkdownUI** (or its successor from the same author, once it's stable). It must handle **streaming** without flicker. Code highlighting comes in M1. See [ADR 0006](decisions/0006-dependency-policy.md).

## The quality bar (required for every UI change)

- [ ] Light **and** dark mode
- [ ] The full Dynamic Type range, including accessibility sizes, with no clipped or truncated content
- [ ] VoiceOver: labels, traits and a sensible reading order. Custom actions for complex rows
- [ ] Reduce Motion and Reduce Transparency are respected
- [ ] **Snapshot tests** in light and dark mode, at the default and largest text sizes, for every component and plugin card
- [ ] `#Preview` exists, driven by `MockProvider` and fakes
- [ ] The XCUITest `performAccessibilityAudit()` passes on the affected screens

## Workflow

1. Mock the screen from Apple's official **iOS 26 Design Resources** (the Figma or Sketch UI kit).
2. Build it in previews using design-system components only.
3. Add snapshots, then run the accessibility audit.
4. New tokens or components go here **and** in the DocC catalog of `IBuddyDesignSystem`.
