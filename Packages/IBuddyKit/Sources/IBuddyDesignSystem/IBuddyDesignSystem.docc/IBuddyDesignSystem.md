# ``IBuddyDesignSystem``

The tokens and shared SwiftUI components behind every IBuddy screen and every plugin card.

## Overview

IBuddy follows Apple's Human Interface Guidelines. System controls get Liquid Glass on their own, and this
module adds the few things Apple doesn't provide: chat bubbles, the composer and result cards.

Feature code and plugins use these tokens instead of literal values:

- Spacing and corner radii come from ``Spacing`` and ``Radius``.
- Color comes from the system's semantic colors, plus one brand tint, ``IBColor/brandTint``.
- Text uses Dynamic Type text styles only.
- Animation comes from ``Motion``, which turns into no motion when Reduce Motion is on.
- Translucent surfaces use `ibSurface(in:)`, which turns opaque when Reduce Transparency is on.

Plugins build their result cards from ``IBCard`` and ``IBListRow``, so a card looks like the rest of the app.

## Topics

### Tokens

- ``Spacing``
- ``Radius``
- ``IBColor``
- ``Motion``
- ``SurfaceStyle``

### Conversation

- ``MessageBubble``
- ``StreamingText``
- ``MarkdownText``
- ``Composer``
- ``ConfirmationCard``

### Cards and lists

- ``IBCard``
- ``IBListRow``
- ``EmptyState``
