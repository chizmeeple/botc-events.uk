---
display_2026_cleanup_message: false
name: "Radbrook Community Centre"
based_in: "Shrewsbury"
# Optional: group_id — omit when the stable id matches this file's slug (without .md).
# Set explicitly when renaming the file but keeping the same calendar/API identity.
image: ""
website: "https://www.radbrookcc.org.uk/index.htm"
meetup: ""
facebook: "https://www.facebook.com/Radbrook-Community-Cent"
discord: ""
bgg: ""
description: >-
  Blood on the Clocktower in Shrewsbury
locations:
  radbrook-community-centre:
    name: "Radbrook Community Centre"
    address: "Calverton Way, Shrewsbury SY3 6DZ"
    lat: 52.69748873367987
    lng: -2.7761590981539848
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
  nerdy:
    name: Nerdy
    address: 3-5 Mardol, Shrewsbury, SY1 1PP
    lat: 52.709205
    lng: -2.755929
    website: https://www.n3rdys.uk/
events:
  recurring:
    - eventname: "Blood on the Clocktower"
      # Stable ID for this series (unique within this group; used in calendar UIDs).
      event_id: "radbrook-cc-weekly-friday"
      signup: "https://www.radbrookcc.org.uk/index.htm"
      cost: "Unknown"
      startdate: 2026-04-10
      starttime: 1830
      endtime: 2230
      rrule: "FREQ=WEEKLY;BYDAY=FR;UNTIL=20261231T223000"
      exdate:
        - 2026-10-30
      location: "radbrook-community-centre"
  adhoc:
    - eventname: "Halloween Special"
      special_event_id: halloween-special-20261101
      signup: "https://www.radbrookcc.org.uk/index.htm"
      cost: "Unknown"
      startdate: 2026-11-01
      starttime: 1200
      endtime: 2000
      location: "radbrook-community-centre"
    - eventname: "Blood on the Clocktower"
      special_event_id: blood-on-the-clocktower-20270108
      signup: https://www.facebook.com/clocktowershrewsbury/?locale=sw_KE
      cost: £4
      startdate: 2027-01-08
      starttime: 1800
      endtime: 2200
      location: nerdy
      source: google-form
    - eventname: "Blood on the Clocktower"
      special_event_id: blood-on-the-clocktower-20270115
      signup: https://www.facebook.com/clocktowershrewsbury/?locale=sw_KE
      cost: "First Free £8 after"
      startdate: 2027-01-15
      starttime: 1830
      endtime: 2230
      location: radbrook-community-centre
      source: google-form
    - eventname: "Blood on the Clocktower"
      special_event_id: blood-on-the-clocktower-20270122
      signup: https://www.facebook.com/clocktowershrewsbury/?locale=sw_KE
      cost: £4
      startdate: 2027-01-22
      starttime: 1800
      endtime: 2200
      location: nerdy
      source: google-form
---
