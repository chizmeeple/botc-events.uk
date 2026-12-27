#!/usr/bin/env ruby
# frozen_string_literal: true

require "date"

require_relative "event_notification"

$failures = 0

def check(condition, message)
  unless condition
    warn "FAIL: #{message}"
    $failures += 1
  end
end

notification = Date.new(2026, 12, 25)
check(EventNotification.window_end(notification) == Date.new(2027, 2, 19), "eight-week window ends on 19 February 2027")

open_rule = "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU"
capped = EventNotification.cap_rrule(open_rule, "1530", notification)
check(capped == "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU;UNTIL=20270219T153000", "open series stops eight weeks after the notification")

earlier = "FREQ=WEEKLY;BYDAY=FR;UNTIL=20261231T211500"
check(EventNotification.cap_rrule(earlier, "2115", notification) == earlier, "earlier explicit UNTIL stays in place")

later = "FREQ=WEEKLY;BYDAY=FR;UNTIL=20271231T230000"
check(
  EventNotification.cap_rrule(later, "2300", notification) == "FREQ=WEEKLY;BYDAY=FR;UNTIL=20270219T230000",
  "UNTIL later than the window is brought back to the window"
)

check(EventNotification.rolling_until?(capped, notification), "window UNTIL is recognised as the rolling cutoff")
check(!EventNotification.rolling_until?(earlier, notification), "2026 cleanup UNTIL is not the rolling cutoff")

club = <<~MD
  ---
  name: Evesham Barons TGS
  based_in: Evesham
  group_id: evesham-barons-tgs
  description: Sunday games.
  events:
    recurring:
      - eventname: Blood on the Clocktower
        event_id: sunday-evesham-games-2027
        startdate: 2027-01-10
        starttime: 1030
        endtime: 1530
        rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU"
        location: wallace-house
      - eventname: Blood on the Clocktower
        event_id: sunday-evesham-games
        startdate: 2026-06-28
        starttime: 1030
        endtime: 1530
        rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU;UNTIL=20261231T153000"
        location: wallace-house
  ---
MD

updated = EventNotification.apply_to_club_content(club, notification)
check(updated.include?("last_event_notification: 2026-12-25"), "stores the group notification date")
check(updated.include?('rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU;UNTIL=20270219T153000"'), "caps the open 2027 series")
check(updated.include?('rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU;UNTIL=20261231T153000"'), "leaves the 2026 series end date unchanged")

extended = EventNotification.apply_to_club_content(updated, Date.new(2027, 1, 10))
check(extended.include?("last_event_notification: 2027-01-10"), "moves the notification date forward")
check(extended.include?("UNTIL=20270307T153000"), "extends the rolling UNTIL by eight weeks from the new date")
check(extended.include?("UNTIL=20261231T153000"), "does not extend the earlier 2026 series")

if $failures.positive?
  warn "#{$failures} failure(s)"
  exit 1
end

puts "event notification tests passed"
