# design-system Specification

## Purpose

Gives every screen and every plugin card one native, accessible look and feel. It follows Apple's Human Interface Guidelines and Liquid Glass, with a quality bar every UI must meet.

## Requirements

### Requirement: UI adapts to Dynamic Type without losing content
All screens and cards SHALL use Dynamic Type text styles. At every text size, including the largest accessibility size, no text SHALL be clipped or truncated in a way that hides information.

#### Scenario: Largest accessibility text size
- **WHEN** the system text size is the largest accessibility size
- **THEN** chat messages, the composer, confirmation cards and the reminders card show all their information without clipping

### Requirement: UI supports light and dark appearance
All screens and cards SHALL be legible and correct in both light and dark appearance, using system semantic colors.

#### Scenario: Dark appearance
- **WHEN** the system appearance is dark
- **THEN** all screens and cards render with dark-appropriate colors and sufficient contrast

### Requirement: UI is fully usable with VoiceOver
Every interactive element SHALL have an accessibility label. Chat messages SHALL be read in conversation order, each with its author (you or IBuddy). Streaming updates SHALL NOT interrupt VoiceOver repeatedly.

#### Scenario: Send a message with VoiceOver
- **WHEN** VoiceOver is on and the user navigates the chat screen
- **THEN** the user can reach the text field and the send control, both labelled, and send a message

#### Scenario: Accessibility audit passes
- **WHEN** the system accessibility audit runs on the chat and Settings screens
- **THEN** it reports no issues

### Requirement: Motion and transparency preferences are respected
When Reduce Motion is on, animations SHALL be replaced with non-motion transitions. When Reduce Transparency is on, translucent (glass) surfaces SHALL become opaque.

#### Scenario: Reduce Transparency
- **WHEN** Reduce Transparency is on
- **THEN** the composer renders on an opaque background

#### Scenario: Reduce Motion
- **WHEN** Reduce Motion is on and an answer streams in
- **THEN** no sliding or scaling animations are used

### Requirement: Plugin cards share the app's visual language
Cards rendered by plugins SHALL use the shared components and tokens, so they match the app's spacing, typography, colors and corner radii.

#### Scenario: Reminders card uses shared components
- **WHEN** the reminders card is shown
- **THEN** it uses the shared card, row and typography components, and matches the app in light and dark appearance at all text sizes
