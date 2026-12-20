# Proposal

## Why

Reminders is the only plugin that touches the user's own data, so IBuddy can answer "what's on my reminders?" but not "what's my day like?" or "put the dentist on Friday at 3". The calendar is the second thing people ask a personal assistant about, and it is the first plugin that lets the model **change** and **delete** something that other people may also be on. That makes it the right test of confirmations and untrusted content before email arrives (M11).

Trying it on the iPhone (2026-12-20) showed that **a request in Portuguese never reached the calendar**. Tools are offered only when the message contains one of the plugin's English keywords, so "O que tá no meu calendário hoje?" gave both ChatGPT and the on-device model no tools, and both said they couldn't see the calendar. Hard-coded keywords break for every language and every phrasing nobody listed, and adding another language's words would only move the problem. Replays on the Mac showed two more failures: once a refusal is in the conversation, the on-device model repeats it even when it has the tools, and with the tools offered it often answers a request in Portuguese with invented events instead of calling `list_events`. A first fix, a separate on-device picker that read only the latest message, then failed on the iPhone in a long conversation: "Okay, I needed this to be 4 times longer", said about a poem, made the model call `add_reminder`, because the picker couldn't see what "this" was and its forced tool call left the model no way out. The current practice (Apple's Foundation Models guidance and `Skills`, Anthropic's and OpenAI's tool search) is that the model that answers, with the conversation in view, decides which tools it needs, and that a forced tool call always has a way out. So this change replaces keyword routing for every plugin with that, and moves the app to iOS 27 for the Foundation Models controls it needs.

## What Changes

- A native **Calendar plugin** (`IBuddyPluginCalendar`) over EventKit, modelled on the Reminders plugin, with four tools:
  - `list_events` (read, untrusted): the events in a date range, optionally in one calendar, each marked with whether IBuddy can change it.
  - `add_event` (write): a title, a start, an end or a length, and optionally a calendar, a location and alerts ("a day before"). Its output is trusted only when it holds nothing read from the calendar.
  - `update_event` (write, untrusted output): change an event's title, time, location or alerts. The event is named by its identity from the listing; the new values are separate fields.
  - `delete_event` (destructive, untrusted output): remove one event.
- A **calendar card** that lists events with their times in the device's time zone and 12/24-hour setting, grouped by day when it covers several, and shows ten at first with "Show all". Each event is its own button that opens Calendar on that day, with a full VoiceOver label and its title as the Voice Control name. The card for an added or changed event shows its alerts.
- Full Calendar access is asked for on first use, in the same way as Reminders. The usage string is added to `App/Info.plist`. Write-only access counts as no access.
- **Only what the model needs leaves EventKit:** title, start, end, all-day, calendar name, location, whether the event repeats, whether IBuddy can change it, and an opaque id.
  - Notes, attendees, organizers, URLs, conferencing links and map coordinates are never passed on.
  - A location that holds a link, an email address, a phone number, a run of nine or more digits, or a passcode keyword in English or Portuguese becomes "Online meeting". The note about overlapping events follows the same rules as a listing.
  - A calendar or account named after an email address is named by its account kind and a number taken from the order of the calendars' identifiers ("Google 2"), so the name doesn't change between listings.
  - Invitations the user hasn't answered are listed as "Invitation (not answered)", without their title or location, because invitation spam can put an attacker's text in the calendar with no action from the user.
  - Cancelled events and invitations the user declined are left out. The Birthdays calendar is listed, and the docs say it shows contacts' names.
- "Remind me the day before" is an **alert on the event**, so it takes one confirmation. When the user asks for the reminder to be in Reminders, the model uses the Reminders plugin, which asks on its own.
- Changing or deleting is **limited to events that only the user is on** (no other attendees, and no organizer other than the user), and to **one occurrence** of a repeating event. Events with other people are shown, marked as not changeable, and never changed, because changing them can notify other people. Shared calendars can't be detected through EventKit, so every confirmation names the calendar instead.
- **The confirmation comes first, the checks that need the calendar come after it.** A confirmation for `update_event` and `delete_event` names the event by the title, start and calendar the model gave, and says "only this one of a repeating event" when the model says it repeats. After approval, the tool loads the stored event and changes it only when the title, the start, the calendar and whether it repeats all match, so a model that names the wrong event cannot change another one. Whenever a check that needs the calendar fails (a mismatch, other people on the event, a read-only calendar, an unknown calendar, a default calendar that changed, an end before the start, too many alerts, a title or location that is too long, nothing to change), nothing changes, even though the user approved, and the model is told why. No PluginSDK change is made for this.
- **Confirmations show everything that will be written.** They are localized sentences built from the same planned event that is saved: the weekday, date and time in the device's time zone, the calendar (the default calendar by name when Calendar access allows), the location, the alerts, and for a change, every new value. Nothing they don't name is written. Model text is cleaned first: line breaks and hidden or direction-changing characters are removed, so an event title cannot fake a second paragraph or reorder the sentence.
- **A delete confirmation is marked as one, in the app and in Siri.** `delete_event` is the first destructive tool to reach the UI, and today its confirmation would look exactly like adding a reminder. `ConfirmationRequest` gains `isDestructive` (IBuddyCore, additive), the approve button becomes a red "Delete", and Siri offers a destructive "Delete" instead of "Continue". The confirmation sheet scrolls, so the longest summaries keep their buttons reachable at the largest text size.
- **The confirmation's reason line becomes general.** After untrusted content, an always-allowed write still confirms and says why. Today the line says "…used results from the web or from an attachment", which is wrong after reading the calendar (and already wrong after reading Reminders). It becomes "Asking because this conversation used content that someone else may have written."
- **Adding an event from Siri in one sentence.** A spike on the iPhone (2026-12-19) showed that Siri refuses "Ask IBuddy to add … to my calendar", but routes *"Create an event in IBuddy: dentist Friday at 3pm"* to an intent that adopts the iOS 27 calendar schema (`.calendar.createEvent`), once that intent can offer a default calendar. `CreateCalendarEventIntent` turns what Siri parsed into a prompt and runs the normal turn, so the Calendar plugin's confirmation, checks and history all apply. The schema has no alerts, so "remind me the day before" works through the app, the Action Button, or "Ask IBuddy" followed by the request.
  - A second spike round showed that Siri still routes to the intent when the app targets iOS 26 and the calendar types are marked iOS 27, and that the intent can end with no event.
  - It also showed the model claiming "I've added Dentist" when nothing was added, and answering in another language. So **Siri reports only an event that was actually added**. The turn's result gains each tool run that wasn't declined, and whether it failed (`QuickActionResult.toolOutcomes`, IBuddyAgent, additive). The intent returns the event and says a line IBuddy builds only when `add_event` succeeded. Otherwise it says "Nothing was added to your calendar."
  - Long turns and permissions the app must ask for continue in IBuddy, as "Ask IBuddy" does. The phone must be unlocked.
  - The same intent is a "Create Event" action in Shortcuts, where an automation can fill the title from text someone else wrote. So its turn offers the model only `add_event`, with no web search, and the fields lose their quote marks and are capped.
  - Siri sees calendar names only after unlock, and only the user's real writable calendars are accepted. Events can't be looked up through the intent.
  - "default" always means the default calendar, so a shared calendar titled "Default" can't receive an event meant for the user's own.
- **The model that answers chooses the plugins it needs, not keywords and not a separate picker** (design decision 20), for every plugin and in any language:
  - A cloud model (ChatGPT) is offered every enabled plugin's tools while they fit within its limit, and decides itself which to use. So read tools are offered on every ChatGPT turn, which lets injected text try to read the calendar into a web search even when the user didn't ask about it. The person accepted that risk for usability; writes still confirm. When the tools no longer fit, recently used plugins come first, then registration order.
  - The on-device model gets each enabled plugin as an **opener**, described by the plugin's one-line summary, and opens the plugins it needs inside the session that answers, so it chooses with the whole conversation, the photo and earlier tool calls in view. Opening a plugin adds its tools to the same response.
  - Its first step is a required choice with a way out: open a plugin, call an open plugin's tool, or **reply** without one. So it can't answer a question about the user's data from memory or from an earlier refusal without choosing to, and it is never forced into a plugin it doesn't need: "make this longer" about a poem replies, and "and tomorrow?" after a listing opens Calendar again. It all runs in one session and one response (an iOS 27 Dynamic Profile). Every plugin starts the turn closed.
  - Openers and the reply choice are the on-device provider's own: they are never shown, saved or confirmed, and the names `reply` and `open_…` are reserved for them.
  - The separate picker built first (and its fallback and deadline) is removed. Measured on the Mac against the evals plus ten follow-up cases, the new design passed 99 of 105 runs, against 60 of 70 for the picker, with an unwanted write only for "remember his name" (the picker also wrote for the poem); turns that use a plugin took about a second longer, and replies without one were a little faster.
  - The Siri create-event turn is offered only `add_event`, must call it, and keeps that limit when it continues in IBuddy, so the model can't claim an event it didn't add.
  - A plugin's summary is capped at 200 characters on one line, because it now describes the plugin's opener.
  - The keyword router and the manifest's routing hints are removed. A plugin is described to the model by its name and summary only. This is a PluginSDK change (the SDK moves to 0.5.0).
- **The minimum is iOS 27 and macOS 27** (design decision 21), for the tool-calling control above, and so the Foundation Models additions of iOS 27 (Dynamic Profiles) can be used without availability checks. The on-device model's real context size is read instead of assumed. The `@available(iOS 27, *)` marks on the Siri intent and the other iOS 27 checks go away. An ADR records it.
- Evals: a fake calendar in the eval runner, three calendar scenarios, and routing scenarios in several languages, including requests that need no tool.

## Capabilities

### New Capabilities
- `calendar`: reading, adding, changing and deleting events in the user's calendars, with confirmations, untrusted output, the limits on shared and repeating events, and Calendar access on first use.

### Modified Capabilities
- `security`: the confirmation shown after untrusted content says it is asking because the conversation used content someone else may have written, instead of naming only the web and attachments.
- `quick-actions`: the same line in the Siri confirmation; adding an event from Siri in one sentence, with Siri reporting only an event that was added, and continuing in IBuddy when needed.
- `confirmations`: a confirmation for a destructive tool is marked as one, in the app and in Siri, and a long confirmation scrolls at every text size.
- `design-system`: the calendar card uses the shared components, including a new card section header, and card titles and section headings are VoiceOver headings.
- `tool-routing`: the model that answers chooses the plugins it needs, from their summaries, in any language; a cloud model gets every enabled tool that fits; the on-device model opens plugins inside its own session, and its first step is a required choice that includes replying without a plugin; a request about the conversation uses no plugin; the Siri create-event turn must call `add_event`.
- `plugin-sdk`: the manifest no longer declares routing hints; its summary also tells the assistant when the plugin is needed; the tool names `reply` and `open_…` are reserved.
- `chat-attachments`: the paste scenarios no longer depend on the iOS version.
- `context-budget`: when a request's tools come in groups the model opens, the budget counts the tools that can be open at once and the provider's openers, not every tool sent.
- `providers`: providers declare whether they can force a tool call and whether they open tool groups on demand, and only the on-device provider does either; the on-device provider opens groups inside one response, keeps its openers to itself, and gives the model one fixed line about them next to the system message; a ChatGPT request may ask for no web search; the on-device provider uses the model's real context size and maps its context error.

Model routing (which provider answers) is unchanged.

## Out of scope

- Changing or deleting a whole repeating series or "this and all future" occurrences, and creating repeating events.
- Adding attendees, sending invitations, or answering invitations.
- Moving an event to another calendar, and creating or deleting calendars.
- Finding free time, conflict resolution, travel time, and weather.
- Checking the event against the calendar before the confirmation (an async `confirmationSummary`). It changes the PluginSDK, the Agent and the Siri confirmation path; the check after approval is safe, and a wasted confirmation is the cost. If Try it shows wasted confirmations are common, it becomes its own change.
- Refusing shared calendars. EventKit has no public way to tell that a calendar is shared or belongs to someone else.
- A cap on destructive calls per turn. A follow-up.
- Changing or deleting events from Siri in one sentence (the `updateEvent` and `deleteEvent` schema intents), and alerts from Siri in one sentence (the create-event schema has none). "Ask IBuddy" followed by the request still covers them.
- Leaving out calendars the user hid in the Calendar app. EventKit does not say which ones are hidden.
- Calendar colours in the card. The card keeps the app's one brand tint.
- Fixing the Reminders card, which is one button whose VoiceOver label hides its rows. It becomes a follow-up.
- Telling the user in the chat that calendar results went to ChatGPT, as attachments do. A follow-up.
- The SDK `CalendarService` capability and the backend choice in Settings (`add-capability-backends`, M9). The plugin is a plain plugin for now, as Reminders is.
- Google Calendar or Outlook accounts that are not set up in the system Calendar. Accounts that are set up there already appear through EventKit.
- `extend-user-memory`, the other half of M2.
- The app's privacy manifest and App Store privacy label. They declare no collected data, though reminder results already reach OpenAI when ChatGPT is the model; calendar results add to that. A follow-up, since it predates this change.
- A Settings switch for calendar data going to the cloud. It follows the plugin's data policy, which allows ChatGPT, as Reminders does.
- OpenAI's `tool_search` with deferred tools, for when the enabled tools no longer fit within ChatGPT's limit. A later change, once there are that many tools and the ChatGPT sign-in backend is known to accept it.
- The utilities package's `Skills` type itself. It loads instructions rather than tools, and would add a dependency; the openers follow the same pattern with the Dynamic Profile the provider already uses.
- One opener with a plugin argument instead of one per plugin. It may scale better once there are many plugins; a follow-up, measured with the evals.
- Remembering a fact the user tells it ("remember his name"). The on-device model turns it into a reminder, which the confirmation catches; `extend-user-memory` is where it belongs.
- Offering the on-device model more than six tools now that its context is larger. A follow-up, measured with the evals.

## Impact

- **Roadmap:** M2 (Calendar + memory), north star #2 (part). Demo phrases: *"Add dentist Friday 3pm to my calendar and remind me the day before"* in the app, from the Action Button, and from Siri after "Ask IBuddy"; and *"Create an event in IBuddy: dentist Friday at 3pm"* to Siri in one sentence.
- **Code:**
  - Plugin: the new target `IBuddyPluginCalendar` and its tests, in `Packages/IBuddyPlugins`.
  - App: in `App/AppEnvironment.swift`, the plugin in `makeCatalog`, the Orchestrator built with `PluginToolRouter`, and a `#if DEBUG` calendar fixture; `NSCalendarsFullAccessUsageDescription` in `App/Info.plist`; the destructive Siri action in `App/Intents/AskIBuddyIntent.swift`.
  - Evals: the Evals package.
  - IBuddyCore: the reason line in `Localizable.xcstrings`; `ConfirmationRequest.isDestructive`.
  - IBuddyAgent: the Orchestrator sets `isDestructive`; `QuickActionResult.toolOutcomes`, filled by `QuickActionRunner`; `TurnInput.allowedTools`, which limits a turn's tools and turns off web search.
  - IBuddyAgent routing: `ToolRouter.select` becomes `async` and returns the tools, their groups and the tool use; `PluginToolRouter` replaces `KeywordToolRouter`, which is deleted (its untagged tests are ported): every tool that fits for a cloud model, every plugin as a group with a required choice for the on-device model, exactly the allowed tools with a required call for the Siri turn; the router no longer receives the message text; the plugin catalog leaves out tools with reserved names; `Orchestrator.init` no longer defaults its router; `TurnInput.allowedTools` survives a resume. The picker built first is removed, and `ModelToolRouter`, without its picker, deadline and memory, becomes `PluginToolRouter`.
  - IBuddyCore: `ChatRequest.toolUse` (`.auto` by default, `.required(toolNames:)` or `.chooseFirst`) and `ChatRequest.toolGroups`, sent only to a provider that declares the new `ProviderCapabilities.supportsForcedToolCalls` or `supportsToolGroups`. The `PluginPicker` port built first is removed.
  - IBuddyProviders: the Apple provider opens tool groups and requires the first choice with a Dynamic Profile (openers and `reply` as its own tools), forces the Siri turn's call the same way, maps the iOS 27 model errors, and reads the model's context size instead of assuming 4,096 tokens. The on-device picker built first is removed.
  - PluginSDK: `RoutingHints` and `PluginManifest.routingHints` are removed, and `SemanticVersion.sdk` becomes 0.5.0; the Reminders and Calendar manifests drop their hints.
  - Build settings: `IPHONEOS_DEPLOYMENT_TARGET` 27.0 in `Config/Base.xcconfig`, and `swift-tools-version: 6.4` in the three `Package.swift` files, with `.iOS(.v27)`/`.macOS(.v27)` in the two packages and `.macOS(.v27)` in `Evals`; the iOS 27 availability checks are removed; CI runs on a macOS 27 host.
  - The plugin's three public functions for the app: `CalendarPlugin.writableCalendars(permissions:)`, `CalendarPlugin.sanitized(_:limit:)` (with the public `titleLimit` and `locationLimit`) and `CalendarPlugin.addedEvent(in:)`.
  - IBuddyDesignSystem: the reason line in `Localizable.xcstrings`; `ConfirmationCard`'s destructive style; a new `IBCardSectionHeader`; a heading trait on `IBCard`'s title. Also `docs/DESIGN.md` and DocC. The confirmation snapshots are re-recorded.
  - IBuddyUI: a scrolling `ConfirmationSheet`.
  - UI tests: a `#if DEBUG` UI-test fixture and `AccessibilityUITests` coverage for the calendar card.
  - `App/Intents/CreateCalendarEventIntent.swift`: the calendar schema intent and its entities (`@available(iOS 27, *)` until the iOS 27 minimum removes it); `App/Intents/CalendarEventSiri.swift`: its prompt and spoken lines; `App/Intents/IntentSupport.swift`: the Siri action and continuation handling it shares with `AskIBuddyIntent`.
- **PluginSDK changes: routing hints are removed, the summary is capped at 200 characters and the name at 40, each on one line with no control or format characters, and the tool names `reply` and `open_…` are reserved** (SDK 0.5.0). Both plugins are compiled into the app and updated with it. `ToolRouter.select` becoming `async` changes an `IBuddyAgent` protocol whose only implementations are in this repo. `Orchestrator.init` losing its `router:` default and the deletion of `KeywordToolRouter` also break source for `IBuddyAgent` callers, all of them in this repo. Everything else is additive: the new `ConfirmationRequest`, `QuickActionResult`, `TurnInput`, `ChatRequest` and `ProviderCapabilities` fields have defaults, and `ToolUse` gains a case. `SystemPermission.calendar`, `EventKitPermissionAdapter` (which already treats write-only access as denied) and the permission check script already know Calendar.
- **No new dependency.** EventKit and CryptoKit are system frameworks.
- **Docs:**
  - `docs/plugins/calendar.md`.
  - `docs/SECURITY_MODEL.md`: the Calendar row (shared calendars, Birthdays, one always-allow covering every calendar), a Siri and Shortcuts row for the calendar intent, the reason line and destructive confirmations, and calendar events as an injection source in the web-search row.
  - The ADR 0016 addendum: a dated line accepting calendar data as an injection source.
  - `docs/DESIGN.md`: the section header and destructive confirmations.
  - The roadmap status.
  - A new ADR 0019 for iOS 27 as the minimum, and the iOS 26 mentions in `AGENTS.md`, `README.md`, `docs/DESIGN.md`, ADR 0002, ADR 0015, `.claude/agents/ui-reviewer.md` and the ADR index.
  - Tool routing in `docs/ARCHITECTURE.md`, `docs/WRITING_A_PLUGIN.md`, the SDK's DocC (`BuildYourFirstPlugin.md`, the version notes) and the `new-plugin` skill: no routing hints, a summary that says when the plugin is needed, the reserved tool names, and how the on-device model opens plugins.
  - The Evals README: the routing scenarios, including the follow-ups about the conversation, and their pass rate and time.
  - `docs/SECURITY_MODEL.md` and the ADR 0016 addendum: the accepted risk of read tools on every ChatGPT turn.
