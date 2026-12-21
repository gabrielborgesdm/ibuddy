# chat Specification

## Purpose

The in-app conversation experience: sending messages, watching answers stream in, stopping them, and finding past conversations, which are organized into projects (starting with "General").

## Requirements

### Requirement: Answers stream into the conversation
When the user sends a message, the assistant's answer SHALL appear progressively as it streams. While it is streaming, the composer SHALL offer a stop control instead of send.

#### Scenario: Streaming answer
- **WHEN** the user sends "hello"
- **THEN** the assistant message appears and grows as fragments arrive
- **AND** the send control becomes a stop control until the answer finishes

#### Scenario: Stop a streaming answer
- **WHEN** the user taps stop while an answer is streaming
- **THEN** streaming stops, the partial answer is kept and marked as stopped, and the send control returns

### Requirement: Errors are shown in the conversation with a retry
When a turn fails, the conversation SHALL show the error's user-presentable message, and a retry action that resends the same message.

#### Scenario: Turn fails and is retried
- **WHEN** a turn fails because the model is unavailable, and the user taps retry after it becomes available
- **THEN** the same message is sent again and the answer streams normally

### Requirement: Conversations persist and belong to a project
Every conversation SHALL belong to exactly one project. A project named "General" SHALL always exist, and new conversations SHALL go into it unless another project is chosen. Conversations, and the messages within them, SHALL persist across app launches.

#### Scenario: General project exists on first launch
- **WHEN** the app launches for the first time
- **THEN** a project named "General" exists and contains no conversations

#### Scenario: Conversation survives relaunch
- **WHEN** the user has a conversation and the app is relaunched
- **THEN** the conversation and all its messages are shown in history

#### Scenario: New conversation shows the whole thread
- **WHEN** the user starts a new conversation and sends two messages
- **THEN** both questions and both answers are shown, the same as when the conversation is reopened from history

#### Scenario: Empty new conversation is not kept
- **WHEN** the user starts a new conversation and leaves it without sending anything
- **THEN** no empty conversation appears in history

#### Scenario: Deleting a conversation removes its messages
- **WHEN** the user deletes a conversation
- **THEN** the conversation and all its messages no longer exist

### Requirement: Conversations get automatic titles
A new conversation SHALL be titled from its first user message. When that message has no text, the conversation SHALL be titled from its attachments: the first document's name, or, with images only, the number of photos. The user MAY rename it.

#### Scenario: Automatic title
- **WHEN** the user starts a conversation with "remind me to buy milk tomorrow"
- **THEN** the conversation gets a short title derived from that message

#### Scenario: Rename a conversation
- **WHEN** the user renames a conversation to "Groceries"
- **THEN** history shows "Groceries" as its title, including after the app is relaunched

#### Scenario: Title from an attachment-only message
- **WHEN** the user starts a conversation by sending a PDF named "lease.pdf" with no text
- **THEN** the conversation is titled "lease.pdf" in history

#### Scenario: Title from photos only
- **WHEN** the user starts a conversation by sending two photos with no text
- **THEN** the conversation is titled "2 photos" in history

### Requirement: Assistant answers render markdown
Assistant messages SHALL render markdown, including paragraphs, headings, emphasis, inline code, lists, links, block quotes, tables and code blocks, both while streaming and after. Code blocks SHALL show their language when the answer names one, keep their line breaks and indentation, scroll sideways instead of wrapping, and offer a Copy button that copies the code only. Tables wider than the screen SHALL scroll sideways.

#### Scenario: List in an answer
- **WHEN** the assistant answers with a markdown bulleted list
- **THEN** the list renders as a list, not as raw markdown characters

#### Scenario: Code block with copy
- **WHEN** the assistant answers with a fenced code block marked `swift`
- **THEN** the code is shown in a monospaced block labelled "swift", with its indentation kept
- **AND** tapping the block's Copy button puts exactly the code, without the fences or label, on the clipboard, and the button shows a checkmark and "Copied" for about 1.5 seconds

#### Scenario: Long code line scrolls
- **WHEN** a code block has a line longer than the screen is wide
- **THEN** the line is not wrapped, and the block scrolls sideways to show the rest

#### Scenario: Wide table
- **WHEN** the assistant answers with a table of eight columns
- **THEN** it renders as a table with a header row, and scrolls sideways instead of squeezing the columns

#### Scenario: Code block still streaming
- **WHEN** an answer is streaming and a code block has been opened but not yet closed
- **THEN** the text so far is shown inside a code block, not as raw markdown

### Requirement: Answers are laid out like a conversation with ChatGPT
User messages SHALL appear in a bubble aligned to the trailing edge. Assistant answers SHALL use the full width of the conversation, with no bubble. Each message SHALL still be read by VoiceOver with its author.

#### Scenario: Question and answer layout
- **WHEN** the user sends "hello" and the assistant answers
- **THEN** "hello" is in a bubble on the trailing side, and the answer is full width below it with no bubble

### Requirement: A finished answer offers to copy it
When a turn has finished or was stopped, one row of actions SHALL appear under its last answer, with Copy and Share for the whole turn's answer text. Copy SHALL put the markdown and a plain-text version on the clipboard. The row SHALL NOT appear while the turn is running, and SHALL be reachable with VoiceOver.

#### Scenario: Copy an answer
- **WHEN** an answer has finished and the user taps Copy under it
- **THEN** the whole answer is on the clipboard as markdown and as plain text, the button shows a checkmark and "Copied" for about 1.5 seconds, and VoiceOver announces "Copied"

#### Scenario: Answer with a tool call in the middle shows one action row at the end
- **WHEN** the model writes a sentence, calls a tool, and then writes the rest of the answer
- **THEN** no action row appears after the first sentence, and once the turn finishes one row appears under the end of the answer
- **AND** its Copy copies both parts of the answer

#### Scenario: No actions while streaming
- **WHEN** an answer is still streaming
- **THEN** no Copy or Share action is shown under it

#### Scenario: Stopped answer can be copied
- **WHEN** the user stops an answer partway through
- **THEN** the partial answer shows the Copy and Share actions, along with the note that it was stopped

### Requirement: Each answer names the model that wrote it
A finished answer's action row SHALL name the model that wrote it, such as "On this iPhone" or the ChatGPT model's name, including when a turn was answered by a model other than the one the conversation's title shows. VoiceOver SHALL read it after the answer's text.

#### Scenario: Answer from a different model than the title shows
- **WHEN** the conversation's model is on-device, a turn stopped, and the user tapped Answer with ChatGPT
- **THEN** the title still shows the on-device model, and the answer's action row names the ChatGPT model that answered

#### Scenario: Answer from the conversation's model
- **WHEN** a turn is answered by the conversation's model
- **THEN** the answer's action row names that model

#### Scenario: Model label survives relaunch
- **WHEN** a ChatGPT model answered a turn and the app is relaunched
- **THEN** reopening the conversation shows that model's name in the answer's action row

### Requirement: Messages have a context menu
Touching and holding a user message SHALL offer Copy and Select Text, and touching and holding an answer SHALL offer Copy, Share and Select Text, without breaking text selection in answers. Copy and Share SHALL wait for the turn to end, since they take the whole turn. Select Text SHALL open the message's own text, as plain text, in a sheet where any part of it can be selected.

#### Scenario: Copy your own message
- **WHEN** the user touches and holds one of their sent messages and chooses Copy
- **THEN** the message's text is on the clipboard

#### Scenario: Select part of an answer
- **WHEN** the user touches and holds an answer and chooses Select Text
- **THEN** a sheet shows the answer's text without its markdown, the user can select and copy any part of it, and Done closes the sheet

### Requirement: IBuddy shows that it is working on an answer
Whenever a turn is running and no text is arriving and no tool is running, the conversation SHALL show a thinking indicator where the answer continues. While text streams, a marker SHALL show under the text, in the place the action row will take, so finishing doesn't move the text. Both SHALL disappear when the turn finishes, stops or fails.

#### Scenario: Thinking before the first words
- **WHEN** the user sends a message and the model hasn't produced any text yet
- **THEN** a thinking indicator is shown where the answer will appear, and VoiceOver announces once that IBuddy is thinking

#### Scenario: Marker while streaming
- **WHEN** the answer's first words arrive
- **THEN** the thinking indicator is replaced by the text, followed by a streaming marker

#### Scenario: After a tool finishes and before text, the thinking indicator returns
- **WHEN** a tool has finished and the model hasn't written the next words yet
- **THEN** the tool status is replaced by the thinking indicator

#### Scenario: Answer finishing doesn't move the text above it
- **WHEN** an answer finishes streaming and its action row appears
- **THEN** the answer's text stays where it was on screen

#### Scenario: With VoiceOver, a turn with a tool announces each step once
- **WHEN** VoiceOver is on and a turn thinks, runs the Reminders tool and then answers
- **THEN** VoiceOver announces that IBuddy is thinking, the tool status, and that IBuddy answered, each once, and doesn't announce the streaming words one by one

#### Scenario: Indicator goes away on failure
- **WHEN** the turn fails before any text arrives
- **THEN** the thinking indicator is replaced by the error and its retry action

### Requirement: The conversation says which tool is running
While a tool runs during a turn, the conversation SHALL show a one-line status naming what it is doing, in the place of the thinking indicator, until the tool finishes. Each tool in a turn SHALL replace the previous status.

#### Scenario: Status while checking reminders
- **WHEN** the model calls the Reminders plugin's tool to list reminders
- **THEN** the conversation shows "Checking Reminders…" until the tool returns

#### Scenario: Status while waiting for confirmation
- **WHEN** a tool is waiting for the user to confirm it
- **THEN** the status says IBuddy is waiting for confirmation, not that it is running the tool

### Requirement: Scrolling follows the answer only while the user is at the bottom
The conversation SHALL open at its latest message. While content grows, it SHALL keep the newest text in view only if the user is at the bottom. Whenever the user is scrolled away from the bottom, the view SHALL stay where they are and show a button that jumps to the latest message. Sending a message SHALL scroll to it.

#### Scenario: Reading earlier messages while streaming
- **WHEN** an answer is streaming and the user scrolls up to an earlier message
- **THEN** the view stays on that message as the answer grows, and a jump-to-latest button appears

#### Scenario: Jump to latest
- **WHEN** the jump-to-latest button is shown and the user taps it
- **THEN** the view scrolls to the newest text, the button disappears, and the view follows the answer again

#### Scenario: Jump-to-latest when nothing is streaming
- **WHEN** no answer is streaming and the user scrolls up in a long conversation
- **THEN** the jump-to-latest button appears

#### Scenario: Opening a saved conversation shows the latest message
- **WHEN** the user opens a long saved conversation from history
- **THEN** the latest message is in view

#### Scenario: Keyboard keeps the latest message visible
- **WHEN** the user is at the bottom of a conversation and the keyboard appears
- **THEN** the latest message stays visible above the composer

### Requirement: The model can be chosen for each conversation
The conversation's title SHALL be a menu that shows the conversation's model by name and where it runs, and lists the models IBuddy can use by display name. Choosing one SHALL make it answer this conversation's next turns, even mid-answer. A new conversation SHALL start with the default model from Settings and SHALL keep it once its first message is sent, even if the default changes later. The choice SHALL be saved with the conversation, and SHALL NOT be changed by IBuddy on its own.

#### Scenario: Switch this conversation to ChatGPT
- **WHEN** the default model is on-device, the user opens the title menu in a conversation and chooses a ChatGPT model, and sends a message
- **THEN** the title shows that ChatGPT model, and ChatGPT answers the message

#### Scenario: Menu says what moving to the cloud sends
- **WHEN** the conversation's model is on-device and the user opens the title menu
- **THEN** the ChatGPT section says that earlier messages and attachments in this conversation will be sent to OpenAI

#### Scenario: The title names the on-device model
- **WHEN** a conversation's model is the on-device model
- **THEN** the title says "Apple Intelligence" with "On this iPhone" under it

#### Scenario: Choosing while an answer streams
- **WHEN** an answer is streaming and the user chooses another model in the title menu
- **THEN** the streaming answer continues with its model, and the next turn uses the chosen one

#### Scenario: Choice belongs to one conversation
- **WHEN** the user chose ChatGPT in one conversation and then starts a new conversation
- **THEN** the new conversation shows and uses the default model from Settings

#### Scenario: Choice survives relaunch
- **WHEN** the user chose a model for a conversation and the app is relaunched
- **THEN** reopening the conversation shows and uses that model

#### Scenario: Unavailable models are explained
- **WHEN** the user is signed out of ChatGPT and opens the title menu
- **THEN** ChatGPT is listed but can't be chosen, with the reason "Signed out", and the menu offers a way to Settings → Providers

#### Scenario: The title shows a problem before sending
- **WHEN** a conversation's model is a ChatGPT model and the user is signed out of ChatGPT
- **THEN** the title's subtitle says "Signed out" instead of where the conversation runs, before the user sends anything

#### Scenario: A row shows its most important mark
- **WHEN** the user is signed out of ChatGPT, an image is attached, and the user opens the title menu
- **THEN** each ChatGPT row shows only "Signed out" and can't be chosen, while a model that is available but can't see images is marked so and can still be chosen

#### Scenario: Models that can't see the attached images are marked
- **WHEN** an image is attached in the composer and the user opens the title menu
- **THEN** each model that can't read images is marked as unable to see images

#### Scenario: Models that can't take that many images are marked
- **WHEN** more images are attached in the composer than a model can take, and the user opens the title menu
- **THEN** that model is marked with how many images it takes, and can still be chosen

#### Scenario: Picker in a conversation that stays on-device
- **WHEN** the conversation stays on-device because it holds content that can't leave the device
- **THEN** the title shows the on-device model, cloud models can't be chosen, and the menu says why

#### Scenario: Chosen model no longer offered
- **WHEN** a conversation's chosen ChatGPT model is no longer in the account's model list and the user sends a message
- **THEN** the turn stops with the "model not offered" warning, which points to the model menu at the top of the conversation instead of Settings; the conversation's model is not changed; the title still shows the model's name with "No longer offered" under it; and the title menu shows the model as no longer offered
- **AND** choosing another model in the title menu and tapping Retry answers the message with it

#### Scenario: A new conversation keeps the default it started with
- **WHEN** the default model is on-device, the user sends a message in a new conversation without opening the title menu, and then changes the default in Settings to ChatGPT
- **THEN** that conversation's title still shows the on-device model and its next turn is answered on-device, and a conversation started afterwards uses ChatGPT

### Requirement: The conversation says when IBuddy is searching the web
While the model searches the web during a turn, the conversation SHALL show one "Searching the web…" status in the place of the thinking indicator. Searches in a row SHALL count as one step, and the status SHALL stay until text arrives, a tool runs or the turn ends. A search after the answer's first words SHALL show the status in place of the streaming marker, and the text SHALL continue in the same answer.

#### Scenario: Status while searching
- **WHEN** the user asks "what's the latest iOS version?" and ChatGPT searches the web
- **THEN** the conversation shows "Searching the web…" until the answer's first words arrive

#### Scenario: Several searches in a row
- **WHEN** ChatGPT searches the web three times before writing its answer
- **THEN** "Searching the web…" stays on screen the whole time, with no thinking indicator in between
- **AND** VoiceOver announces it once

#### Scenario: Search after the first words
- **WHEN** ChatGPT writes a sentence, then searches the web, then writes the rest
- **THEN** the status replaces the streaming marker under the sentence while the search runs, and the rest continues in the same answer

#### Scenario: VoiceOver announces the search once
- **WHEN** VoiceOver is on and a turn searches the web and then answers
- **THEN** VoiceOver announces that IBuddy is searching the web once, and doesn't repeat it while the search runs

#### Scenario: Search status goes away when the turn is stopped
- **WHEN** the user taps stop while the model is searching the web, before any text
- **THEN** the search status disappears, no Sources button appears, and the conversation shows what a turn stopped before its first words shows today

### Requirement: Answers that cite web pages list their sources
When a turn's answer cited web pages, its action row and its long-press menu SHALL offer Sources. Sources SHALL list each cited page once, in the order first cited, with its title and its site, which is taken from the address, never from the title. Showing the list SHALL load nothing from the web. Tapping a source SHALL open the page in the user's default browser. Sources SHALL be saved with the answer.

#### Scenario: Sources after a search
- **WHEN** an answer that cited three web pages has finished
- **THEN** its action row shows Sources, and tapping it lists the three pages, in the order the answer first cited them, with their titles and sites

#### Scenario: Opening a source
- **WHEN** the user taps a source in the list
- **THEN** that exact cited address is handed to the system to open in the user's default browser

#### Scenario: Site comes from the address
- **WHEN** a cited page's title says "apple.com" but its address is on another site
- **THEN** the list shows the address's site, not "apple.com", under the title

#### Scenario: Source without a title
- **WHEN** a cited page has an empty title
- **THEN** the list shows its site as the title and its path below it

#### Scenario: Answer without citations has no Sources
- **WHEN** an answer cited no web pages, including one built from a search with no cited pages
- **THEN** its action row and long-press menu offer no Sources

#### Scenario: Search, a tool, then the rest of the answer
- **WHEN** ChatGPT searches, writes a sentence citing one page, calls the Reminders tool, and writes the rest citing another page
- **THEN** one Sources appears under the end of the answer and lists both pages

#### Scenario: Sources survive relaunch
- **WHEN** an answer with sources was saved and the app is relaunched
- **THEN** the conversation shows the same Sources with the same pages

#### Scenario: Stopped answer keeps the sources it cited
- **WHEN** the user stops an answer after it has cited one web page
- **THEN** the stopped answer's action row shows Sources listing that page

#### Scenario: Answer cut off by a provider stop keeps its sources
- **WHEN** an answer has cited one web page and the turn then stops because ChatGPT's plan limit is reached
- **THEN** the partial answer shows Sources listing that page, above the stop card

#### Scenario: Action row with Sources at a large text size on a small iPhone
- **WHEN** an answer with sources finishes at text size xxxLarge on a 375-point-wide screen
- **THEN** the model label, Sources, Copy and Share are all fully visible, none is truncated, and Copy and Share are in the same place as on an answer without sources

#### Scenario: Sources with VoiceOver and large text
- **WHEN** VoiceOver is on, an answer cited three pages, and the text size is the largest accessibility size
- **THEN** the Sources button reads "Sources, 3", each source reads its full title, its site and that it is a link, and every title and site is shown in full with nothing truncated

### Requirement: Inline citations show as source chips
A citation the answer writes inline, as a web link in parentheses after the cited text, SHALL show as a compact chip in its place, naming the site taken from the link's address. Tapping a chip SHALL open the page in the user's default browser. While an answer streams, a citation that hasn't finished arriving SHALL show nothing, never brackets or a partial address. Other links SHALL stay ordinary links.

#### Scenario: Citation shows as a chip
- **WHEN** an answer says "The latest version is iOS 27.3. ([apple.com](https://www.apple.com/newsroom/…))"
- **THEN** the sentence ends with a chip that reads "apple.com", and no brackets or address are shown

#### Scenario: Tapping a chip opens the page
- **WHEN** the user taps a citation chip
- **THEN** that exact cited address is handed to the system to open in the user's default browser

#### Scenario: Chip names the address's site
- **WHEN** a citation's link text says "apple.com" but its address is on another site
- **THEN** the chip names the address's site, not "apple.com"

#### Scenario: Chip with VoiceOver
- **WHEN** VoiceOver reaches a citation chip
- **THEN** it reads "Source: apple.com, link", and activating it opens the page

#### Scenario: Chips at the largest text size
- **WHEN** an answer with three citation chips is shown at the largest accessibility text size
- **THEN** every chip is shown in full, wrapping with the text, and none is truncated

#### Scenario: Citations never look like raw markdown while streaming
- **WHEN** an answer with citations streams and finishes
- **THEN** each citation appears as a chip once it has fully arrived, and no bracket, raw address or citation marker is visible at any point

#### Scenario: Ordinary link stays a link
- **WHEN** an answer contains a link in the middle of a sentence, not in parentheses after it
- **THEN** it shows as an ordinary link with its text, not as a chip

### Requirement: Answers that cite notes list them as sources
A citation of a note or a vault file SHALL show as a chip titled with its name ("Lisbon trip", "Report.pdf"), and the answer's Sources SHALL list cited notes and files in a Notes section above Web, each with its title and where in it the passage is. A citation SHALL only open a document a tool returned in that turn; any other citation SHALL show as plain text.

#### Scenario: Note citation chip
- **WHEN** an answer cites the section "Return flight" of the note "Lisbon trip"
- **THEN** the sentence ends with a chip titled "Lisbon trip", VoiceOver reads it as "Note: Lisbon trip", and tapping it opens the note's preview at that section

#### Scenario: File citation chip
- **WHEN** an answer cites page 4 of "Report.pdf" in the vault
- **THEN** the chip is titled "Report.pdf", VoiceOver reads it as "File: Report.pdf", and the Sources row shows "Report.pdf" with "p. 4" below it

#### Scenario: Faked note citation
- **WHEN** an answer contains a note citation that names a note no tool returned in that turn
- **THEN** it shows as plain text and opens nothing

#### Scenario: Note citations never show raw while streaming
- **WHEN** an answer with note citations streams and finishes
- **THEN** each appears as a chip once it has fully arrived, and no bracket or `ibuddy-source` text is visible at any point

#### Scenario: Sources with notes and web pages
- **WHEN** an answer cited two notes and one web page
- **THEN** its Sources reads "Sources, 3" and lists the two notes under Notes, each with its title and section, above the web page under Web

### Requirement: The conversation says when IBuddy searches or reads notes
While the model searches the vault, the status line SHALL say "Searching your notes…"; while it reads a note, "Reading <note title>…". VoiceOver SHALL announce each step once. When search matched by words only, a footnote under the answer SHALL say so with the reason, once per answer.

#### Scenario: Status while reading a long-titled note
- **WHEN** the model reads a note whose title is 80 characters long, at the largest accessibility text size
- **THEN** the status line reads "Reading <title>…" in full, wrapping and not cut off, and VoiceOver announces it once

#### Scenario: Sources are the same after a reload
- **WHEN** an answer links one note and a card in the same turn opens another, and the conversation is closed and opened again
- **THEN** the chat holds the same notes live and after the reload (those the answer links and those its cards open, not the other search hits), Sources lists the note the answer links, and the card's Open works in both

#### Scenario: An id opens only a note of its own turn
- **WHEN** two turns each cite a note and the user opens a link in the first answer
- **THEN** the link opens the note of its own turn, and an id issued in another turn opens nothing

#### Scenario: Notes found before a stop can still be cited after it
- **WHEN** a turn finds notes, stops, and the user answers with another model or resumes
- **THEN** the answer that follows can cite those notes, and their links open

#### Scenario: Words-only footnote
- **WHEN** an answer used two searches that both matched by words only because the model is still downloading
- **THEN** one footnote under the answer says "Searched your notes by words only: the search model is still downloading.", and VoiceOver reads it after the answer, because the footnote is part of the answer's own view

#### Scenario: Footnote when the model isn't downloaded
- **WHEN** an answer searched by words only because the search model isn't downloaded
- **THEN** the footnote has a "Download Search Model…" button that asks "Download the search model?" in place, and after Download the footnote says "Downloading the search model. Answers will improve when it's ready."

#### Scenario: Status while writing
- **WHEN** the user approved adding text to Senhas
- **THEN** the status line says "Adding to Senhas…" until the write finishes; creating a note says "Creating test 123…", a change "Changing Contas mensais…", the daily note "Adding to today's daily note…", and a photo "Saving IMG_1234.heic to your vault…"

### Requirement: Checklists in answers read as checklists
A Markdown task list in an answer, "- [ ]" and "- [x]", SHALL show as checkboxes in a secondary color, read by VoiceOver as "<text>, done" and "<text>, not done", and SHALL NOT be tappable. A note citation written with "https://" in front of the note link SHALL open the note's preview, never the browser.

#### Scenario: Task list written by the model
- **WHEN** an answer contains "- [x] Rent" and "- [ ] Insurance"
- **THEN** they show as a ticked and an empty box, not as text with brackets

#### Scenario: Note cited by its path
- **WHEN** the on-device model writes "[Senhas](Pessoal/Senhas.md)" and the turn read that note
- **THEN** it shows as the note's chip and opens its preview; a path the turn didn't read shows as plain text

#### Scenario: Image follow-up fails on the device
- **WHEN** the on-device model reads a note with an image and the follow-up request with the image fails
- **THEN** the answer is written from the note's text without the image, and "Something went wrong" isn't shown

#### Scenario: Note link with https in front
- **WHEN** the on-device model cites a note as "([roteiro](https://ibuddy-source://s1jw))" and the id is in the answer's ledger
- **THEN** it shows as the note's chip and opens its preview
