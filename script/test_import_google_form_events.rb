#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"
require "yaml"
require "date"

$failures = 0

def check(condition, message)
  unless condition
    warn "FAIL: #{message}"
    $failures += 1
  end
end

CLUB = <<~MD
  ---
  name: Example Group
  based_in: Leeds
  group_id: example-group
  description: Friendly games in Leeds.
  locations:
    the-kings-arms:
      name: The King's Arms
      address: 12 High Street, Leeds, LS1 1AA
      lat: 53.7960
      lng: -1.5476
  events:
    adhoc:
      - eventname: Blood on the Clocktower
        special_event_id: blood-on-the-clocktower-20261201
        signup: https://example.test/old
        cost: £4
        startdate: 2026-12-01
        starttime: 1900
        endtime: 2200
        location: the-kings-arms
  ---
MD

Dir.mktmpdir do |dir|
  clubs_dir = File.join(dir, "clubs")
  FileUtils.mkdir_p(clubs_dir)
  club_path = File.join(clubs_dir, "leeds-example-group.md")
  File.write(club_path, CLUB)

  csv_path = File.join(dir, "january.csv")
  File.write(csv_path, <<~CSV)
    Group name,Town,Event date,Start time,End time,Venue,Cost,Sign-up link
    Example Group,Leeds,2027-01-16,18:00,22:00,The King's Arms,£5,https://example.test/jan
  CSV

  env = { "BOTC_CLUBS_DIR" => clubs_dir }
  import = File.expand_path("import_google_form_events.rb", __dir__)
  _out, err, status = Open3.capture3(env, "ruby", import, "--csv", csv_path)
  check(status.success?, "first import exits 0 (#{err})")

  data = YAML.safe_load(File.read(club_path).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  adhoc = data.dig("events", "adhoc")
  added = adhoc.find { |ev| ev["startdate"].to_s == "2027-01-16" }
  check(!added.nil?, "adds the January form date")
  check(added && added["source"] == "google-form", "marks imported events as google-form")
  check(added && added["signup"] == "https://example.test/jan", "stores the form signup link")
  check(added && added["starttime"].to_s == "1800", "normalises start time to HHMM")
  check(data["display_2026_cleanup_message"] == false, "clears the 2026 cleanup flag for a 2027 date")
  old = adhoc.find { |ev| ev["startdate"].to_s == "2026-12-01" }
  check(old && !old.key?("source"), "does not add source to existing events")

  File.write(csv_path, <<~CSV)
    Group name,Town,Event date,Start time,End time,Venue,Cost,Sign-up link
    Example Group,Leeds,2027-01-16,18:30,22:00,The King's Arms,£6,https://example.test/jan-amended
  CSV

  _out, err, status = Open3.capture3(env, "ruby", import, "--csv", csv_path)
  check(status.success?, "re-process exits 0 (#{err})")

  data = YAML.safe_load(File.read(club_path).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  updated = data.dig("events", "adhoc").find { |ev| ev["startdate"].to_s == "2027-01-16" }
  check(updated && updated["cost"] == "£6", "re-process updates cost")
  check(updated && updated["signup"] == "https://example.test/jan-amended", "re-process updates signup")
  check(updated && updated["starttime"].to_s == "1830", "re-process updates start time")
  check(data.dig("events", "adhoc").count { |ev| ev["startdate"].to_s == "2027-01-16" } == 1, "re-process does not duplicate the date")
end

if $failures.positive?
  warn "#{$failures} failure(s)"
  exit 1
end

puts "google form import tests passed"
