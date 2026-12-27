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
  EventSource.summary_line(nil, discord_link: discord) == "Event information source not specified; this usually means it was posted in this Discord server: #{discord}",
  "missing source uses the BotC Events UK Discord link"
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
check(lines[5] == CalendarDescription::DISCLAIMER, "description includes the disclaimer after the links")
check(lines[6] == "", "a blank line follows the disclaimer")
check(lines[7].include?("BOTC UK Events Discord server"), "description includes the Discord source line")
managed_by = "This event is automatically managed by botc-events.uk: https://github.com/chizmeeple/botc-events.uk"
check(lines[8] == "", "a blank line follows the source note")
check(lines[9] == managed_by && lines.size == 10, "description ends with the automatically managed line")

unknown_row = row.merge("source" => nil)
unknown_row.delete("source")
unknown_text = CalendarDescription.build(
  unknown_row,
  page_url: "https://botc-events.uk/clubs/chester-botches/",
  discord_link: discord
)
unknown_lines = unknown_text.split("\n", -1)
check(unknown_lines[4] == "", "unknown-source descriptions keep a blank line before the disclaimer")
check(unknown_lines[5] == CalendarDescription::DISCLAIMER, "unknown-source descriptions include the disclaimer after the links")
check(unknown_lines[6] == "", "unknown-source descriptions keep a blank line after the disclaimer")
check(
  unknown_lines[7] == "Event information source not specified; this usually means it was posted in this Discord server: #{discord}",
  "unknown-source descriptions use the BotC Events UK Discord sentence"
)
check(unknown_lines[8] == "" && unknown_lines[9] == managed_by, "unknown-source descriptions end with the automatically managed line")
check(!unknown_text.include?("Event information source not specified."), "unknown-source descriptions do not use the no-link fallback")

no_signup = row.merge("signup" => "")
no_signup_text = CalendarDescription.build(
  no_signup,
  page_url: "https://botc-events.uk/clubs/chester-botches/",
  discord_link: discord
)
no_signup_lines = no_signup_text.split("\n", -1)
check(!no_signup_text.include?("Event sign-up:"), "missing signup omits the sign-up prefix")
check(no_signup_lines[2] == "More information: https://botc-events.uk/clubs/chester-botches/", "page-only descriptions still prefix the group page")
check(no_signup_lines[-5] == CalendarDescription::DISCLAIMER, "page-only descriptions still include the disclaimer")
check(no_signup_lines[-6] == "", "page-only descriptions keep a blank line before the disclaimer")
check(no_signup_lines[-4] == "", "page-only descriptions keep a blank line after the disclaimer")
check(no_signup_lines[-3].include?("BOTC UK Events Discord server"), "page-only descriptions still include the source note")
check(no_signup_lines[-2] == "" && no_signup_lines[-1] == managed_by, "page-only descriptions end with the automatically managed line")

if $failures.positive?
  warn "#{$failures} failure(s)"
  exit 1
end

puts "event source tests passed"
