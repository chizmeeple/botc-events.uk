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
club_discord = "https://discord.gg/club-example"
check(
  EventSource.summary_line(nil, club_discord: club_discord) == "Event information source not specified; this usually means it was posted in this Discord server: #{club_discord}",
  "missing source uses the club Discord link"
)
check(
  EventSource.summary_line(nil) == EventSource::UNKNOWN_NO_DISCORD,
  "missing source without a club Discord link uses the no-link fallback"
)
check(
  !EventSource.summary_line(nil).include?(discord),
  "missing source does not invent the site Discord link"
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
lines = text.split("\n", -1)
check(lines[0] == "Regular sessions in Chester", "description starts with the group description")
check(lines[1] == "", "a blank line follows the group description")
check(lines[2] == "Event sign-up: https://example.test/book", "description prefixes the signup link")
check(lines[3] == "More information: https://botc-events.uk/clubs/chester-botches/", "description prefixes the group page")
check(lines[4] == "", "a blank line follows the calendar links")
check(lines[5].include?("BOTC UK Events Discord server"), "description includes the Discord source line")
check(lines[6] == "", "a blank line follows the source note")
check(lines[7] == CalendarDescription::DISCLAIMER, "description ends with the disclaimer")

unknown_row = row.merge("source" => nil, "discord" => club_discord)
unknown_row.delete("source")
unknown_text = CalendarDescription.build(
  unknown_row,
  page_url: "https://botc-events.uk/clubs/chester-botches/",
  discord_link: discord
)
unknown_lines = unknown_text.split("\n", -1)
check(unknown_lines[4] == "", "unknown-source descriptions keep a blank line before the source note")
check(
  unknown_lines[5] == "Event information source not specified; this usually means it was posted in this Discord server: #{club_discord}",
  "unknown-source descriptions use the club Discord sentence"
)
check(unknown_lines[6] == "", "unknown-source descriptions keep a blank line after the source note")
check(unknown_lines[7] == CalendarDescription::DISCLAIMER, "unknown-source descriptions still end with the disclaimer")

no_signup = row.merge("signup" => "")
no_signup_text = CalendarDescription.build(
  no_signup,
  page_url: "https://botc-events.uk/clubs/chester-botches/",
  discord_link: discord
)
no_signup_lines = no_signup_text.split("\n", -1)
check(!no_signup_text.include?("Event sign-up:"), "missing signup omits the sign-up prefix")
check(no_signup_lines[2] == "More information: https://botc-events.uk/clubs/chester-botches/", "page-only descriptions still prefix the group page")
check(no_signup_lines[-1] == CalendarDescription::DISCLAIMER, "page-only descriptions still end with the disclaimer")

if $failures.positive?
  warn "#{$failures} failure(s)"
  exit 1
end

puts "event source tests passed"
