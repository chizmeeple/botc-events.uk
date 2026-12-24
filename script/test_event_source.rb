#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative "event_source"
require_relative "calendar_description"

$failures = 0

def check(condition, message)
  unless condition
    warn "FAIL: #{message}"
    $failures += 1
  end
end

check(EventSource.valid?(nil), "missing source is valid")
check(EventSource.valid?(""), "blank source is valid")
check(EventSource.valid?("google-form"), "google-form is valid")
check(EventSource.valid?("discord-channel"), "discord-channel is valid")
check(EventSource.valid?("github-update"), "github-update is valid")
check(EventSource.valid?("other"), "other is valid")
check(!EventSource.valid?("unknown"), "unknown is not a stored source value")
check(!EventSource.valid?("discord"), "discord is not a stored source value")

discord = "https://discord.gg/PUTkJXwUJY"
check(
  EventSource.summary_line("google-form", discord_link: discord).include?(discord),
  "google-form summary mentions the Discord server"
)
check(
  EventSource.summary_line("discord-channel", discord_link: discord).include?(discord),
  "discord-channel summary mentions the Discord server"
)
check(
  EventSource.summary_line("github-update").include?(EventSource::REPO_URL),
  "github-update summary links to the repo"
)
check(
  EventSource.summary_line("other") == "Event information source: other.",
  "other summary uses the placeholder line"
)
check(
  EventSource.summary_line(nil) == "Event information source: unknown.",
  "missing source is treated as unknown"
)

row = {
  "description" => "Regular sessions in Chester",
  "club_name" => "BOTChes",
  "signup" => "https://example.test/book",
  "source" => "discord-channel",
}
text = CalendarDescription.build(
  row,
  page_url: "https://botc-events.uk/clubs/chester-botches/",
  discord_link: discord
)
lines = text.split("\n")
check(lines[0] == "Regular sessions in Chester", "description starts with the group description")
check(lines[1] == "https://example.test/book", "description includes the signup link")
check(lines[2] == "https://botc-events.uk/clubs/chester-botches/", "description includes the group page")
check(lines[3].include?("BOTC UK Events Discord server"), "description includes the Discord source line")
check(lines[4] == CalendarDescription::DISCLAIMER, "description ends with the disclaimer")

if $failures.positive?
  warn "#{$failures} failure(s)"
  exit 1
end

puts "event source tests passed"
