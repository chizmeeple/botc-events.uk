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
check(description.include?("\n\n#{CalendarDescription::DISCLAIMER}"), "ICS description leaves a blank line before the disclaimer")
check(description.include?("BOTC UK Events Discord Google Form"), "ICS description names the Google Form source")
check(description.include?(DISCORD_LINK), "ICS description includes the Discord link")
check(description.include?(CalendarDescription::DISCLAIMER), "ICS description includes the disclaimer")
check(Array(event.categories).flatten.map(&:to_s).include?("botc-events.uk"), "ICS event is categorised as botc-events.uk")
check(event.uid.to_s.end_with?("@botc-events.uk"), "ICS UID stays on the botc-events.uk domain")

unknown = row.merge("source" => nil, "discord" => "https://discord.gg/club-example")
unknown.delete("source")
unknown_event = build_club_oneoff_event(unknown, feed_updated)
unknown_description = unknown_event.description.to_s
check(
  unknown_description.include?("Event information source not specified; this usually means it was posted in this Discord server: https://discord.gg/club-example"),
  "missing source uses the club Discord sentence"
)
check(unknown_description.include?("\n\nEvent information source not specified;"), "missing source keeps a blank line before the source note")
check(unknown_description.include?("https://discord.gg/club-example\n\n#{CalendarDescription::DISCLAIMER}"), "missing source keeps a blank line after the source note")

unknown_no_discord = row.merge("source" => nil)
unknown_no_discord.delete("source")
unknown_no_discord_event = build_club_oneoff_event(unknown_no_discord, feed_updated)
check(
  unknown_no_discord_event.description.to_s.include?(EventSource::UNKNOWN_NO_DISCORD),
  "missing source without a club Discord link uses the no-link fallback"
)
check(
  !unknown_no_discord_event.description.to_s.include?("this usually means it was posted in this Discord server"),
  "missing club Discord does not invent a server link"
)

github_event = build_club_oneoff_event(row.merge("source" => "github-update"), feed_updated)
check(github_event.description.to_s.include?(EventSource::REPO_URL), "github-update source links to the repo")

if $failures.positive?
  warn "#{$failures} failure(s)"
  exit 1
end

puts "calendar ICS tests passed"
