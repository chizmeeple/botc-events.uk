#!/usr/bin/env ruby
# frozen_string_literal: true

# Validates source/calendar/events.ics produced by script/generate_calendar_ics.rb.
# Usage: ruby script/validate_calendar_ics.rb [path]

require "date"
require "icalendar"
require "yaml"

require_relative "calendar_description"
require_relative "event_source"

def frontmatter_discord_by_group_id(root)
  map = {}
  patterns = [
    File.join(root, "source", "_clubs", "*.md"),
    File.join(root, "source", "_special_events", "*.md")
  ]
  patterns.each do |pattern|
    Dir.glob(pattern).each do |path|
      text = File.read(path)
      next unless text.start_with?("---")

      parts = text.split(/^---\s*$/, 3)
      next if parts.size < 3

      data = YAML.safe_load(parts[1], permitted_classes: [Date])
      next unless data.is_a?(Hash)

      slug = File.basename(path, ".md")
      group_id = data["group_id"].to_s.strip
      group_id = slug if group_id.empty?
      map[group_id] = data["discord"].to_s.strip
    end
  end
  map
end

path = ARGV[0] || File.expand_path("../source/calendar/events.ics", __dir__)

unless File.exist?(path)
  puts "ERROR: #{path} not found (run script/generate_calendar_ics.rb first)"
  exit 1
end

calendars = Icalendar::Calendar.parse(File.read(path))
if calendars.empty?
  puts "ERROR: no VCALENDAR found in #{path}"
  exit 1
end

calendar = calendars.first
errors = []
uids = {}
root = File.expand_path("..", __dir__)
discord_link = EventSource.discord_link_from_config(root)
discord_by_group = frontmatter_discord_by_group_id(root)

calendar.events.each_with_index do |event, i|
  uid = event.uid.to_s.strip
  label = uid.empty? ? "event ##{i}" : uid

  if uid.empty?
    errors << "#{label}: missing UID"
  elsif !uid.end_with?("@botc-events.uk")
    errors << "#{label}: UID must end with @botc-events.uk"
  elsif uids[uid]
    errors << "#{label}: duplicate UID"
  else
    uids[uid] = true
  end

  categories = Array(event.categories).flatten.map(&:to_s)
  unless categories.include?("botc-events.uk")
    errors << "#{label}: missing CATEGORIES:botc-events.uk"
  end

  marker = event.custom_property("x_botc_events_uk") || event.custom_property("X-BOTC-EVENTS-UK")
  marker_value = Array(marker).flatten.first.to_s
  marker_value = marker_value.first.to_s if marker_value.respond_to?(:first) && !marker_value.is_a?(String)
  # icalendar may return Icalendar::Values::Text or arrays of those.
  marker_text = Array(marker).flatten.map { |v| v.respond_to?(:value) ? v.value.to_s : v.to_s }.join
  unless marker_text.upcase.include?("TRUE")
    errors << "#{label}: missing X-BOTC-EVENTS-UK:TRUE"
  end

  source_prop = event.custom_property("x_botc_events_source") || event.custom_property("X-BOTC-EVENTS-SOURCE")
  source_text = Array(source_prop).flatten.map { |v| v.respond_to?(:value) ? v.value.to_s : v.to_s }.join.strip
  source_text = EventSource::IMPLICIT_UNKNOWN if source_text.empty?
  unless source_text == EventSource::IMPLICIT_UNKNOWN || EventSource.known?(source_text)
    errors << "#{label}: invalid X-BOTC-EVENTS-SOURCE #{source_text.inspect}"
  end

  description = event.description.to_s
  description = description.gsub("\\n", "\n")
  unless description.include?(CalendarDescription::DISCLAIMER)
    errors << "#{label}: DESCRIPTION missing disclaimer"
  end

  group_id = uid.split("@", 2).first.to_s.split(".", 2).first
  expected_source = EventSource.summary_line(
    source_text,
    discord_link: discord_link,
    club_discord: discord_by_group[group_id]
  )
  unless description.include?(expected_source)
    errors << "#{label}: DESCRIPTION missing source summary #{expected_source.inspect}"
  end
  unless description.include?("\n\n#{expected_source}\n\n")
    errors << "#{label}: DESCRIPTION missing blank lines around the source summary"
  end

  unless description.include?("https://botc-events.uk/")
    errors << "#{label}: DESCRIPTION missing botc-events.uk page link"
  end
end

if errors.any?
  puts "events.ics validation failed!\n\n"
  errors.each { |e| puts "  - #{e}" }
  exit 1
end

puts "events.ics is valid: #{calendar.events.size} events with source markers and descriptions."
