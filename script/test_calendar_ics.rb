#!/usr/bin/env ruby
# frozen_string_literal: true

require "icalendar"
require "time"

require_relative "generate_calendar_ics"

$failures = 0

def check(condition, message)
  unless condition
    warn "FAIL: #{message}"
    $failures += 1
  end
end

feed_updated = Time.utc(2026, 12, 24, 12, 0, 0)
row = {
  "slug" => "chester-botches",
  "group_id" => "chester-botches",
  "club_name" => "BOTChes",
  "based_in" => "Chester",
  "description" => "Regular sessions in Chester",
  "eventname" => "Blood on the Clocktower",
  "start_time" => "2027-01-16T18:00:00+00:00",
  "end_time" => "2027-01-16T22:00:00+00:00",
  "location" => { "name" => "The Vernon Institute", "address" => "30 Church Road, Chester. CH1 6EN" },
  "signup" => "https://example.test/book",
  "special_event_id" => "blood-on-the-clocktower-20270116",
  "source" => "google-form",
}

event = build_club_oneoff_event(row, feed_updated)
description = event.description.to_s
check(description.include?("Regular sessions in Chester"), "ICS description uses the group description")
check(description.include?("Event sign-up: https://example.test/book"), "ICS description prefixes the signup link")
check(description.include?("More information: https://botc-events.uk/clubs/chester-botches/"), "ICS description prefixes the group page")
check(description.include?("Regular sessions in Chester\n\nEvent sign-up:"), "ICS description leaves a blank line after the group description")
check(description.include?("\n\n#{CalendarDescription::DISCLAIMER}\n\n"), "ICS description leaves blank lines around the disclaimer")
check(description.include?("BOTC UK Events Discord Google Form"), "ICS description names the Google Form source")
check(description.include?(DISCORD_LINK), "ICS description includes the Discord link")
check(description.include?(CalendarDescription::DISCLAIMER), "ICS description includes the disclaimer")
managed_by = "This event is automatically managed by botc-events.uk"
check(description.end_with?("Shared via the BOTC UK Events Discord Google Form: #{DISCORD_LINK}\n\n#{managed_by}"), "ICS description ends with the automatically managed line after the source note")
check(Array(event.categories).flatten.map(&:to_s).include?("botc-events.uk"), "ICS event is categorised as botc-events.uk")
check(event.uid.to_s.end_with?("@botc-events.uk"), "ICS UID stays on the botc-events.uk domain")

unknown = row.merge("source" => nil)
unknown.delete("source")
unknown_event = build_club_oneoff_event(unknown, feed_updated)
unknown_description = unknown_event.description.to_s
unknown_line = "Event information source not specified; this usually means it was posted in this Discord server: #{DISCORD_LINK}"
check(unknown_description.include?(unknown_line), "missing source uses the BotC Events UK Discord sentence")
check(unknown_description.include?("#{CalendarDescription::DISCLAIMER}\n\n#{unknown_line}"), "missing source follows the disclaimer after a blank line")
check(unknown_description.end_with?("#{unknown_line}\n\n#{managed_by}"), "missing source is followed by the automatically managed line")
check(!unknown_description.include?("Event information source not specified."), "missing source does not use the no-link fallback")
check(!unknown_description.include?("Event information source: unknown."), "missing source no longer uses the unknown label")

github_event = build_club_oneoff_event(row.merge("source" => "github-update"), feed_updated)
check(github_event.description.to_s.include?(EventSource::REPO_URL), "github-update source links to the repo")

check(event.location.to_s.include?("30 Church Road"), "confirmed venues populate the ICS location")
check(!description.include?(CalendarDescription::UNCONFIRMED_VENUE), "confirmed venues omit the unconfirmed venue note")

%w[tba tbc].each do |value|
  unconfirmed = build_club_oneoff_event(row.merge("location" => value), feed_updated)
  check(unconfirmed.location.nil?, "#{value} leaves the ICS location empty")
  note = "NOTE: the venue for this event has not yet been confirmed."
  check(unconfirmed.description.to_s.include?("chester-botches/\n\n#{note}\n\n#{CalendarDescription::DISCLAIMER}"), "#{value} adds the unconfirmed venue note before the disclaimer")

  series = build_recurring_series_event([row.merge("location" => value, "event_id" => "series", "special_event_id" => nil, "rrule" => "FREQ=WEEKLY;BYDAY=SA")], feed_updated)
  check(series.location.nil?, "#{value} leaves the recurring ICS location empty")
  check(series.description.to_s.include?(note), "#{value} adds the unconfirmed venue note to recurring series")
end

if $failures.positive?
  warn "#{$failures} failure(s)"
  exit 1
end

puts "calendar ICS tests passed"
