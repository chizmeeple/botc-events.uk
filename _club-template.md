---
name: "{{GROUP_NAME}}"
based_in: "{{GROUP_BASED_IN}}"
# Optional: group_id — omit when the stable id matches this file's slug (without .md).
# Set explicitly when renaming the file but keeping the same calendar/API identity.
# last_event_notification: 2026-12-25  # date we last heard about this group's events.
# Recurring series stop eight weeks after this date unless they already have an earlier UNTIL.
image: ""
website: ""
meetup: ""
aftergame: ""
facebook: ""
instagram: ""
discord: ""
bgg: ""
description: >-
locations:
  the-name:
    name: ""
    address: ""
    lat:
    lng:
    # Optional: extended information such as parking
    # parking:
    #   # Example off-site car park
    #   - onsite: false          # true for on-site parking, false for separate car park
    #     free: false            # true for free, false for paid
    #     name: ""
    #     address: ""
    #     website: ""
    #     lat:
    #     lng:
    #     distance_from_venue_m: 0
    #   # Example on-site parking
    #   - onsite: true
    #     free: true
    #     notes: >-
    #       Any extra information about where to park, access restrictions,
    #       or how busy it gets.
events:
  recurring:
    - eventname: ""
      # Stable ID for this series (unique within this group; used in calendar UIDs).
      event_id: ""
      signup: ""
      cost: ""
      startdate: 2026-02-10
      starttime: 1800
      endtime: 2200
      rrule: "FREQ=MONTHLY;BYDAY=2TU"
      # Optional: end the series (inclusive). Use last occurrence date + endtime.
      # rrule: "FREQ=WEEKLY;BYDAY=TU;UNTIL=20260811T220000"
      # Optional: skip specific dates (YYYY-MM-DD).
      # exdate:
      #   - 2026-08-29
      # Optional: exrule excludes matching recurrence (RFC 5545 EXRULE; emitted as EXDATE in ICS).
      # exrule: "FREQ=MONTHLY;BYDAY=WE;BYSETPOS=-1"
      location: "the-name"
  adhoc:
    - eventname: ""
      # Stable ID for this one-off (unique within this group; used in calendar UIDs).
      special_event_id: ""
      signup: ""
      cost: ""
      startdate: 2026-02-10
      starttime: 1800
      endtime: 2200
      location: "the-name"
      # Optional on new events. Omit on existing events (implicit unknown).
      # Valid values: google-form, discord-channel, github-update, other
      # source: discord-channel
---
