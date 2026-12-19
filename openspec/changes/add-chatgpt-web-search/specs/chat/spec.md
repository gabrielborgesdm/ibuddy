# Spec Delta

## ADDED Requirements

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
