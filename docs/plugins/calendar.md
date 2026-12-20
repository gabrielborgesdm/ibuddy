# Calendar plugin

`IBuddyPluginCalendar` lets the assistant read the person's calendar, and add, change and delete events. It is modelled on the Reminders plugin and is the only place that imports EventKit's event APIs.

- **Permission:** Calendar, full access (`NSCalendarsFullAccessUsageDescription`). It is asked for the first time a tool needs it, never at launch.
- **Data policy:** `.unrestricted`, so event data may go to a cloud model the person chose. Anything marked `cloudAllowed = false` elsewhere in the turn still keeps the turn on the device.
- **Tools:**

| Tool | Effect | What it does |
|---|---|---|
| `list_events` | read | Lists events in a range (at most 93 days), from all calendars or one |
| `add_event` | write | Adds an event, with a start and end (or all day), a location, a calendar and alerts |
| `update_event` | write | Changes the title, time, location or alerts of one event |
| `delete_event` | destructive | Deletes one event. It shows no card |

Reading is untrusted: titles, locations and calendar names can be written by other people. Every tool that changes something asks the person first, unless they chose to always allow adding or changing events; deleting always asks.

## What it never reads or changes

- It never reads notes, URLs, attendees' addresses or coordinates.
- It never changes an event that has other people on it, or one in a read-only calendar. It says so instead.
- A change or delete affects one occurrence of a repeating event, never the series.
- Ids are opaque: a truncated SHA-256 of the EventKit identifier, so text chosen by whoever sent an invitation never reaches the model.

## What the model sees

- **Location:** meeting details are replaced with the localized text "Online meeting". That covers links, email addresses, phone and dial-in numbers (nine or more digits, or a leading "+"), and passcode lines in English and Portuguese. A street address, with its postal code, stays.
- **Calendar names** are the calendar's title. A title shaped like an email address is shown as the account kind ("iCloud 1"). Two calendars with the same name get their account kind added. "Default" always carries its account.
- **Invitations the person has not answered** are listed as "Invitation (not answered)" with their time and calendar, and with no title and no location. Spam invitations are the cheapest way to put someone else's text in front of the model. Cancelled events and declined invitations are not listed.
- **The Birthdays calendar** is listed like any other. It shows contacts' names and birthdays without the Contacts permission.

## Confirmations

The confirmation comes before the tool runs, so every check that needs the calendar runs after the person approves: a mismatch with the stored event, an id that no longer exists, other people on the event, a read-only calendar, an unknown or ambiguous calendar name, a default calendar that changed, an end before the start, too many alerts, an over-long title or location, a change with nothing to change. Each failure changes nothing and says what went wrong.

- Every confirmation names the calendar ("the Family calendar", never "your Family calendar", because EventKit can't say who owns a calendar).
- **Shared calendars** (iCloud, Google, Exchange) aren't refused. Their members see adds, changes and deletes, and a delete removes the event for everyone.
- **One "always allow" for `add_event` (or `update_event`) covers every calendar**, shared ones included. `delete_event` is destructive, so it can never be always-allowed, and after untrusted content every write confirms again.
- A delete shows a red "Delete" button, in the app and in Siri.

## The card

An event listing is a card with one row per event: the title, the calendar and place beneath, and the time trailing. Time trails, as in the Reminders card, rather than leading as in Apple's Calendar, and the card uses the app's one tint rather than calendar colours. A range of more than one day groups rows under a header per day. The card shows the first ten rows, then "Show all N", and "N more in Calendar" opens the Calendar app.

## Siri and Shortcuts

On iOS 27, the plugin adds an event through Apple's calendar schema intent (`CreateCalendarEventIntent`), which does no calendar work itself: it hands the fields to a turn that can call only `add_event`, with no web search, and the person confirms unless adding events is always-allowed.

- Say it in one sentence: "Create an event in IBuddy: dentist Friday at 3pm" or "Use IBuddy to add …".
- "… to my calendar in IBuddy" goes to Apple's Calendar instead.
- Alerts have no field in the intent. For "… and remind me the day before", use the app, the Action Button, or "Ask IBuddy" followed by the request.
- It needs iOS 27 and an unlocked phone. Calendar names are offered to Siri only while the phone is unlocked, and "Default calendar" is always offered.
- When no time is said, Siri fills in the current time.
- Siri reports an event only when one was really added, from what the tools did, never from the model's words.
- Changing and deleting by Siri, and looking events up through the intent, are not offered.
