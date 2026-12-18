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

Dictation adds five more, all driven by one `ComposerDictation` value that holds plain text and closures, so the design system never imports a speech framework:

- `Composer` with a `ComposerDictation` shows a mic just before send. Without one it looks and behaves as before. While listening, and at accessibility text sizes, the words or the field take the first row and the controls a second one.
- `DictationTranscript` takes the field's place while listening. Settled words are primary and words that may still change are secondary. It grows to six lines and then scrolls with the newest words in view. New words replace the old without animation, so nothing shows twice while the recognizer corrects itself. VoiceOver reads only the settled words.
- `DictationLevelMeter`: seven bars that follow the voice, or a still `waveform` symbol with Reduce Motion on.
- `LanguageChip`: a globe, the language's name and a chevron, dropping to a short code when space is tight. Its label always has the full name.
- `ComposerNotice`: one line above the field for a denied permission, an offline or failed download, or an interrupted session, with "Open Settings" or "Try Again" when there is something to do.

Snapshots of these use the opaque surface: over glass, dimmed text and the chip's fill are drawn with vibrancy, which snapshots don't capture.

`ProviderStopCard` (IBuddyUI) shows why a turn ended without an answer from the chosen provider. It has the reason as a title and a sentence, then one or two buttons: the main action (for example "Answer on this iPhone" or "Sign in again") and, when there is a second way out, a plain one. Buttons use `ProviderStopCard.CardButton` so they keep a 44pt target and wrap at accessibility sizes. Once answered, or when a new message arrives, the buttons go away and the card turns into a one-line note. The ChatGPT settings section (`ChatGPTSettingsSection`) uses stock Form rows, with a text sign-in button because OpenAI provides no official asset.

Plugins **must** build their result cards from these components. The SDK re-exports the design system, so a plugin's card looks like the rest of the app.

### Liquid Glass

- Use `.glassEffect()` and `GlassEffectContainer` for the **composer**. Other surfaces use standard materials.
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
