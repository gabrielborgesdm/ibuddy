# design-system Specification

## Purpose

Gives every screen and every plugin card one native, accessible look and feel. It follows Apple's Human Interface Guidelines and Liquid Glass, with a quality bar every UI must meet.

## Requirements

### Requirement: UI adapts to Dynamic Type without losing content
All screens and cards SHALL use Dynamic Type text styles. At every text size, including the largest accessibility size, no text SHALL be clipped or truncated in a way that hides information.

#### Scenario: Largest accessibility text size
- **WHEN** the system text size is the largest accessibility size
- **THEN** chat messages, the composer, confirmation cards and the reminders card show all their information without clipping

#### Scenario: New chat pieces at the largest text size
- **WHEN** the system text size is the largest accessibility size
- **THEN** attachment chips, composer notices, the answer's actions, code blocks, tables, the tool status and the model picker's menu rows show all their information without clipping, with long file and model names wrapping instead of being cut
- **AND** when the conversation's title truncates a long model name, its VoiceOver label still carries the full name

#### Scenario: Many attachments at the largest text size
- **WHEN** the system text size is the largest accessibility size, the keyboard is up, and the draft has ten attachments and a notice
- **THEN** the attachment list scrolls within a limited height, and the text field and the send control stay on screen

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

#### Scenario: Attach and choose a model with VoiceOver
- **WHEN** VoiceOver is on
- **THEN** the user can open the add menu, attach a file, hear each attachment's name and type, remove it, and open the model picker and hear which model is selected

#### Scenario: Message with attachments read in order
- **WHEN** VoiceOver reads a sent message with an image and a PDF
- **THEN** it reads the author, then each attachment's kind and name, then the text

#### Scenario: Answer read with its model
- **WHEN** VoiceOver reads a finished answer
- **THEN** it reads the author, the answer's text, then the model that answered and the Copy and Share actions

#### Scenario: Composer notice with VoiceOver
- **WHEN** VoiceOver is on and the composer shows that the model can't take the attached images
- **THEN** the notice is announced once, its action and its dismiss control can be reached, each with a touch target of at least 44 points, and the send control's hint says why sending will stop or is unavailable

#### Scenario: Title menu rows with VoiceOver
- **WHEN** VoiceOver is on, an image is attached, and the user opens the title menu
- **THEN** each row is read as the model's name, its mark (such as "Up to 3 images", "Can't see images" or "No longer offered"), and whether it is selected, each once

### Requirement: Motion and transparency preferences are respected
When Reduce Motion is on, animations SHALL be replaced with non-motion transitions. When Reduce Transparency is on, translucent (glass) surfaces SHALL become opaque.

#### Scenario: Reduce Transparency
- **WHEN** Reduce Transparency is on
- **THEN** the composer renders on an opaque background

#### Scenario: Jump button with Reduce Transparency
- **WHEN** Reduce Transparency is on and the jump-to-latest button is shown
- **THEN** the button renders on an opaque background

#### Scenario: Reduce Motion
- **WHEN** Reduce Motion is on and an answer streams in
- **THEN** no sliding or scaling animations are used

#### Scenario: Thinking indicator with Reduce Motion
- **WHEN** Reduce Motion is on and IBuddy is thinking before the first words of an answer
- **THEN** the thinking indicator and the streaming marker are shown without pulsing

#### Scenario: Jump to latest with Reduce Motion
- **WHEN** Reduce Motion is on and the user taps the jump-to-latest button
- **THEN** the conversation moves to the latest message without a scrolling animation

### Requirement: Plugin cards share the app's visual language
Cards rendered by plugins SHALL use the shared components and tokens, so they match the app's spacing, typography, colors and corner radii. In a card whose rows are their own accessibility elements, such as the calendar card, the card's title and any section headings inside it SHALL be headings for VoiceOver. The Reminders card, which is one button, is out of scope.

#### Scenario: Reminders card uses shared components
- **WHEN** the reminders card is shown
- **THEN** it uses the shared card, row and typography components, and matches the app in light and dark appearance at all text sizes

#### Scenario: Calendar card uses shared components
- **WHEN** the calendar card is shown, for one day, for several days, with more than ten events, and for an added event
- **THEN** it uses the shared card, section header, row and typography components, and matches the app in light and dark appearance at all text sizes

#### Scenario: Card titles are headings
- **WHEN** a VoiceOver user moves by headings through a conversation that has a calendar card covering several days
- **THEN** VoiceOver stops on the card's title and on each day heading
