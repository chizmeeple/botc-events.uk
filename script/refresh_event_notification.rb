#!/usr/bin/env ruby
# frozen_string_literal: true

# Set a group's last_event_notification and refresh recurring UNTIL values.
# Usage:
#   ruby script/refresh_event_notification.rb source/_clubs/evesham-barons-tgs.md
#   ruby script/refresh_event_notification.rb --date 2026-12-25 source/_clubs/evesham-barons-tgs.md

require "date"
require "optparse"

require_relative "event_notification"
require_relative "recurrence_rules"

options = { date: nil }
parser = OptionParser.new do |opts|
  opts.banner = "Usage: ruby script/refresh_event_notification.rb [--date YYYY-MM-DD] CLUB.md"
  opts.on("--date DATE", "Notification date (default: today in Europe/London)") { |value| options[:date] = value }
end
parser.parse!(ARGV)

path = ARGV[0].to_s
abort parser.banner if path.empty?
abort "Club file not found: #{path}" unless File.file?(path)

date = EventNotification.parse_date(options[:date])
if options[:date] && date.nil?
  abort "Invalid date: #{options[:date]}"
end
date ||= RecurrenceRules::TZ.now.to_date

content = File.read(path)
updated = EventNotification.apply_to_club_content(content, date)
if updated == content
  puts "#{path}: already current for #{date.iso8601}"
else
  File.write(path, updated)
  puts "#{path}: last_event_notification #{date.iso8601}"
end
