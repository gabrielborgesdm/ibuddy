# ``IBuddyDesignSystem``

The tokens and shared SwiftUI components behind every IBuddy screen and every plugin card.

## Overview

IBuddy follows Apple's Human Interface Guidelines. System controls get Liquid Glass on their own, and this
module adds the few things Apple doesn't provide: chat bubbles, the composer and result cards.

Feature code and plugins use these tokens instead of literal values:

- Spacing and corner radii come from ``Spacing`` and ``Radius``.
- Color comes from the system's semantic colors, plus one brand tint, ``IBColor/brandTint``, and the two tints of a before/after preview, ``IBColor/diffAdded(_:)`` and ``IBColor/diffRemoved(_:)``, which keep primary text at 4.5:1 or more in light and dark.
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

A user's message is a bubble on the trailing side (``UserMessage``). An assistant's answer is full width with no
bubble (``AnswerLayout``), and under it one slot holds a ``StreamingMarker`` while it streams and then
``AnswerActions``, so the text doesn't move. ``ThinkingIndicator`` and ``ToolStatusLine`` say IBuddy is working, and
``JumpToLatestButton`` brings the conversation back to its newest message.

- ``UserMessage``
- ``MessageBubble``
- ``AnswerLayout``
- ``AnswerActions``
- ``AnswerActionsContent``
- ``ThinkingIndicator``
- ``StreamingMarker``
- ``ToolStatusLine``
- ``JumpToLatestButton``
- ``CopyFeedbackButton``
- ``StreamingText``
- ``MarkdownText``
- ``Composer``
- ``ConfirmationCard``
- ``ChangesView``
- ``MarkdownEditor``

### Web sources

When an answer cites web pages, each citation becomes a ``CitationChip`` under the paragraph that cites it
(``Citations`` finds them), and ``AnswerActions`` offers Sources, a list of ``SourceRow``s built from
``SourceItem``s. Everything opens with `openURL`, in the default browser, and nothing is fetched to show it.

- ``SourceItem``
- ``SourceRow``
- ``CitationChip``
- ``Citations``

### Attachments

An attachment is drawn from an ``AttachmentItem``: a ``AttachmentThumbnail`` for an image and a ``FileChip`` for a
file. ``AttachmentTray`` lists the draft's attachments above the field, and ``SentAttachments`` shows a sent message's.
A ``ComposerAttachments`` gives the composer its **+** menu, its tray and its notice.

- ``AttachmentItem``
- ``AttachmentThumbnail``
- ``FileChip``
- ``AttachmentTray``
- ``SentAttachments``
- ``ComposerAttachments``
- ``ComposerNoticeContent``

### Dictation

The composer gets a mic when it is given a ``ComposerDictation``. While the person speaks, the field is replaced by a
``DictationTranscript`` that dims the words that may still change, and the controls move to a second row with a
``LanguageChip`` and a ``DictationLevelMeter``. A ``ComposerNotice`` above the field says what went wrong and what to
do about it.

- ``ComposerDictation``
- ``DictationTranscript``
- ``DictationLevelMeter``
- ``LanguageChip``
- ``ComposerNotice``

### Notes, files and checklists

A note an answer cites is a ``NoteCitationChip``, which opens the note. ``NoteBlockCard`` draws what a note tool
returned (Markdown, tables, code and tasks), and ``VaultImageStrip`` its pictures, at most six and then "Show all".
``ChecklistCard`` draws a note's tasks as a list the user can tick in the conversation: each row is a toggle, and
the card reports the tap without writing anything. ``SourceStatusRow`` is the row of Settings › Sources: a source's
name, what it is doing and a bar when it has progress, read as one element. The model's own checkboxes in an answer
are drawn by the Markdown theme's `taskListMarker`, in the secondary color, so they aren't taken for the card's.

- ``NoteCitationChip``
- ``NoteBlockCard``
- ``NoteBlocksView``
- ``VaultImageStrip``
- ``ChecklistCard``
- ``ChecklistContent``
- ``SourceStatusRow``
- ``SourceStatusContent``

### Cards and lists

- ``IBCard``
- ``IBCardSectionHeader``
- ``IBListRow``
- ``EmptyState``
