# Spec Delta

## MODIFIED Requirements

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
