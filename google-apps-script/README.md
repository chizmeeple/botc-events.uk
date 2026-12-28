# Google Calendar sync

`Code.js` is GAS-ICS-Sync. It copies [events.ics](https://botc-events.uk/calendar/events.ics)
onto a Google Calendar.

## Current targets

The live mappings write to both calendars:

- **BotC Events UK (sync testing)**  
  Calendar ID: `c_5cb05bbb3866e1eb4c212e1e62443d37ca89d0645720f4e05b2668f7d9105e05@group.calendar.google.com`
- **BOTC in-person Events UK**  
  Calendar ID: `09207310ecebf3ee0e02d94bb6b8c6acadfd9af40f968f7f3b153f7c7629d455@group.calendar.google.com`

Keep the testing mapping unless that calendar is being retired. The sync looks
calendars up by ID. The nickname is only there so the settings and logs stay
readable. If an ID is missing or the script account cannot write to it, that
mapping is skipped and no new calendar is created.

The sync leaves Google Calendar event `source` unset. The ICS `URL` stays in
the feed and in the event description as the signup link. Leaving `source`
unset keeps the calendar name visible on the event.

## Public calendar

**BOTC in-person Events UK** is the public listing calendar:

- Calendar ID: `09207310ecebf3ee0e02d94bb6b8c6acadfd9af40f968f7f3b153f7c7629d455@group.calendar.google.com`
- Public page: https://calendar.google.com/calendar/embed?src=09207310ecebf3ee0e02d94bb6b8c6acadfd9af40f968f7f3b153f7c7629d455%40group.calendar.google.com

The Subscribe to Calendar menu on the events page links to this calendar
through `calendar_id` in `_config.yml`.

That calendar is owned by someone else and still holds manually created events
(Google UIDs, not `@botc-events.uk`). The sync leaves those events alone. A few
late-December 2026 listings may appear twice until those dates have passed.

The Discord reset ends recurring series on 31 December 2026, and the ICS feed
already includes that `UNTIL`. The sync converts `UNTIL` to UTC with the
calendar-year format `yyyy`. Apps Script's `YYYY` is the week-year, and it
turns 31 December 2026 into 2027.

## Identifying and removing synced events

Every generated event is marked so it can be found later:

- `UID` ends with `@botc-events.uk`
- `CATEGORIES:botc-events.uk`
- `X-BOTC-EVENTS-UK:TRUE`
- `X-BOTC-EVENTS-SOURCE` is `google-form`, `discord-channel`, `github-update`, `other`, or `unknown`

GAS-ICS-Sync also stores `fromGAS=true` and the ICS UID in private extended
properties. With `removeEventsFromCalendar = true`, events created by the
script are removed when they disappear from the feed. Events that were typed
into the public calendar by hand are left alone.

To pull our listings off a calendar, remove the mapping or empty the feed and
let the next sync delete `fromGAS=true` events. Do not bulk-delete events that
lack those markers.
