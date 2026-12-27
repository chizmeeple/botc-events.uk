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
  _out, err, status = Open3.capture3(env, "bundle", "exec", "ruby", import, "--csv", csv_path)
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

  _out, err, status = Open3.capture3(env, "bundle", "exec", "ruby", import, "--csv", csv_path)
  check(status.success?, "re-process exits 0 (#{err})")

  data = YAML.safe_load(File.read(club_path).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  updated = data.dig("events", "adhoc").find { |ev| ev["startdate"].to_s == "2027-01-16" }
  check(updated && updated["cost"] == "£6", "re-process updates cost")
  check(updated && updated["signup"] == "https://example.test/jan-amended", "re-process updates signup")
  check(updated && updated["starttime"].to_s == "1830", "re-process updates start time")
  check(updated && updated["eventname"] == "Blood on the Clocktower", "re-process keeps a single eventname field")
  check(data.dig("events", "adhoc").count { |ev| ev["startdate"].to_s == "2027-01-16" } == 1, "re-process does not duplicate the date")
  check(File.read(club_path).scan(/eventname:/).size == 2, "re-process does not duplicate eventname keys")
end

Dir.mktmpdir do |dir|
  clubs_dir = File.join(dir, "clubs")
  FileUtils.mkdir_p(clubs_dir)

  steam = <<~MD
    ---
    name: Steam Crane
    based_in: Bristol
    group_id: bristol-steam-crane
    locations:
      steam-crane:
        name: The Steam Crane Pub
        address: 4-6 North St, Bristol BS3 1HT
        lat: 51.44
        lng: -2.60
    events:
      adhoc:
        - eventname: Games Night
          special_event_id: games-night-20260326
          signup: https://example.test/steam
          cost: £3
          startdate: 2026-03-26
          starttime: 1900
          location: steam-crane
    ---
  MD
  replay = <<~MD
    ---
    name: Replay
    based_in: Bristol
    group_id: bristol-replay
    locations:
      replay:
        name: Replay Board Game Cafe
        address: 196 Cheltenham Rd, Bristol BS6 5RB
        lat: 51.46
        lng: -2.59
    events:
      adhoc:
        - eventname: Blood on the Clocktower
          special_event_id: blood-on-the-clocktower-20260911
          signup: https://example.test/replay
          cost: Unknown
          startdate: 2026-09-11
          starttime: 1800
          location: replay
    ---
  MD
  File.write(File.join(clubs_dir, "bristol-steam-crane.md"), steam)
  File.write(File.join(clubs_dir, "bristol-replay.md"), replay)

  csv_path = File.join(dir, "january-form.csv")
  File.write(csv_path, <<~CSV)
    Timestamp,Date,Town or City,Start time in a 24 hour clock,End time in a 24 hour clock,Venue,What kinds of games are being played?,Price,Sign up link
    23/11/2026 13:35:25,01/01/2027,Bristol,13:00:00,19:00:00,The Steam Crane,Beginner Friendly,£4,https://discord.gg/example
    22/12/2026 20:45:00,06/01/2027,Bristol,18:00:00,22:00:00,"Replay board games cafe, Cheltenham Road",Customs,£9.80,"None, just show up"
  CSV

  env = { "BOTC_CLUBS_DIR" => clubs_dir }
  import = File.expand_path("import_google_form_events.rb", __dir__)
  _out, err, status = Open3.capture3(env, "bundle", "exec", "ruby", import, "--csv", csv_path)
  check(status.success?, "real form headers import exits 0 (#{err})")

  steam_data = YAML.safe_load(File.read(File.join(clubs_dir, "bristol-steam-crane.md")).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  steam_event = steam_data.dig("events", "adhoc").find { |ev| ev["startdate"].to_s == "2027-01-01" }
  check(!steam_event.nil?, "matches Bristol Steam Crane by town and venue")
  check(steam_event && steam_event["starttime"].to_s == "1300", "parses HH:MM:SS start times")
  check(steam_event && steam_event["source"] == "google-form", "marks real-form imports as google-form")

  replay_data = YAML.safe_load(File.read(File.join(clubs_dir, "bristol-replay.md")).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  replay_event = replay_data.dig("events", "adhoc").find { |ev| ev["startdate"].to_s == "2027-01-06" }
  check(!replay_event.nil?, "matches Replay when two Bristol groups share a town")
  check(replay_event && replay_event["signup"] == "https://example.test/replay", "falls back to the club signup when the form has no URL")
end

Dir.mktmpdir do |dir|
  clubs_dir = File.join(dir, "clubs")
  FileUtils.mkdir_p(clubs_dir)
  File.write(File.join(clubs_dir, "york-up-a-level.md"), <<~MD)
    ---
    name: Up A Level
    based_in: York
    group_id: york-up-a-level
    website: https://www.upalevelyork.co.uk/
    locations:
      up-a-level:
        name: Up A Level
        address: 12 Feasegate, York, YO1 8SQ
        lat: 53.96
        lng: -1.08
    events:
      adhoc:
        - eventname: Blood on the Clocktower
          special_event_id: blood-on-the-clocktower-20261031
          signup: https://up-a-level-events.netlify.app/
          cost: £5
          startdate: 2026-10-31
          starttime: 1830
          location: up-a-level
    ---
  MD
  File.write(File.join(clubs_dir, "york-patch.md"), <<~MD)
    ---
    name: Patch
    based_in: York
    group_id: york-patch
    locations:
      the-bonding-warehouse:
        name: Patch York
        address: The Bonding Warehouse, York YO1 6FA
        lat: 53.95
        lng: -1.08
    events:
      adhoc:
        - eventname: Clocktower at Patch
          special_event_id: clocktower-at-patch-20260309
          signup: https://discord.com/channels/1/2
          cost: Unknown
          startdate: 2026-03-09
          starttime: 1800
          location: the-bonding-warehouse
    ---
  MD
  File.write(File.join(clubs_dir, "reading-pentahotel.md"), <<~MD)
    ---
    name: Reading Pentahotel
    based_in: Reading
    group_id: reading-pentahotel
    meetup: https://www.meetup.com/reading-blood-on-the-clocktower-alternate-weekends/
    events:
      recurring:
        - eventname: Reading Pentahotel
          event_id: reading-pentahotel
          signup: https://www.meetup.com/reading-blood-on-the-clocktower-alternate-weekends/
          cost: Free
          startdate: 2026-02-21
          starttime: 1700
          endtime: 2200
          rrule: FREQ=MONTHLY;BYDAY=2SA;UNTIL=20261231T220000
          location:
            name: Pentahotel Reading
            address: Oxford Rd, Reading RG1 7RH
            lat: 51.45
            lng: -0.97
    ---
  MD

  csv_path = File.join(dir, "ambiguous.csv")
  File.write(csv_path, <<~CSV)
    Date,Town or City,Start time in a 24 hour clock,End time in a 24 hour clock,Venue,Price,Sign up link
    16/01/2027,York,18:30:00,22:00:00,York,5,https://up-a-level-events.netlify.app/?e=abc
    23/01/2027,Reading,15:00:00,23:00:00,TBA. Please check the Reading channels for updated info.,Free,https://www.meetup.com/reading-blood-on-the-clocktower-alternate-weekends/events/1
  CSV

  env = { "BOTC_CLUBS_DIR" => clubs_dir }
  import = File.expand_path("import_google_form_events.rb", __dir__)
  out, err, status = Open3.capture3(env, "bundle", "exec", "ruby", import, "--csv", csv_path)
  check(status.success?, "TBA venue import exits 0 (#{out} #{err})")
  check(out.include?("york-up-a-level 2027-01-16"), "uses the signup link when the venue is only the town (#{out} #{err})")

  york = YAML.safe_load(File.read(File.join(clubs_dir, "york-up-a-level.md")).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  check(york.dig("events", "adhoc").any? { |ev| ev["startdate"].to_s == "2027-01-16" }, "adds the York Up A Level date")
  patch = YAML.safe_load(File.read(File.join(clubs_dir, "york-patch.md")).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  check(patch.dig("events", "adhoc").none? { |ev| ev["startdate"].to_s == "2027-01-16" }, "does not assign the York town venue to Patch")
  reading = YAML.safe_load(File.read(File.join(clubs_dir, "reading-pentahotel.md")).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  tba = reading.dig("events", "adhoc")&.find { |ev| ev["startdate"].to_s == "2027-01-23" }
  check(tba && tba["location"] == "tba", "stores a TBA venue as location: tba")

  csv_path = File.join(dir, "reading.csv")
  File.write(csv_path, <<~CSV)
    Date,Town or City,Start time in a 24 hour clock,End time in a 24 hour clock,Venue,Price,Sign up link
    09/01/2027,Reading,15:00:00,23:00:00,Pentahotel,Free,https://www.meetup.com/reading-blood-on-the-clocktower-alternate-weekends/events/1
  CSV
  _out, err, status = Open3.capture3(env, "bundle", "exec", "ruby", import, "--csv", csv_path)
  check(status.success?, "inline-location import exits 0 (#{err})")
  reading_text = File.read(File.join(clubs_dir, "reading-pentahotel.md"))
  check(reading_text.match?(/^  adhoc:\n    - eventname:/), "inserts adhoc events under adhoc when the club previously had only recurring")
  reading = YAML.safe_load(reading_text.split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  added = reading.dig("events", "adhoc")&.find { |ev| ev["startdate"].to_s == "2027-01-09" }
  check(!added.nil?, "adds the Reading Pentahotel date as adhoc")
  check(added && added["location"].is_a?(Hash) && added["location"]["name"] == "Pentahotel Reading", "copies the existing inline venue")

  reimport = lambda do |date, venue|
    File.write(csv_path, <<~CSV)
      Date,Town or City,Start time in a 24 hour clock,End time in a 24 hour clock,Venue,Price,Sign up link
      #{date},Reading,15:00:00,23:00:00,#{venue},Free,https://www.meetup.com/reading-blood-on-the-clocktower-alternate-weekends/events/1
    CSV
    out, err, status = Open3.capture3(env, "bundle", "exec", "ruby", import, "--csv", csv_path)
    data = YAML.safe_load(File.read(File.join(clubs_dir, "reading-pentahotel.md")).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
    iso = Date.strptime(date, "%d/%m/%Y").iso8601
    [status, "#{out} #{err}", data.dig("events", "adhoc").find { |ev| ev["startdate"].to_s == iso }]
  end

  status, log, ev = reimport.call("09/01/2027", "Pentahotel (Tbc)")
  check(status.success? && ev["location"] == "tbc", "re-process replaces an inline venue with location: tbc (#{log})")
  status, log, ev = reimport.call("09/01/2027", "Pentahotel")
  check(status.success? && ev["location"].is_a?(Hash) && ev["location"]["name"] == "Pentahotel Reading", "re-process restores an inline venue once confirmed (#{log})")
  status, log, ev = reimport.call("30/01/2027", "Pentahotel Reading Tbackroom")
  check(status.success? && ev["location"].is_a?(Hash), "only matches tba and tbc as whole words (#{log})")
end

Dir.mktmpdir do |dir|
  clubs_dir = File.join(dir, "clubs")
  FileUtils.mkdir_p(clubs_dir)
  club_path = File.join(clubs_dir, "evesham-barons-tgs.md")
  File.write(club_path, <<~MD)
    ---
    name: Evesham Barons TGS
    based_in: Evesham
    group_id: evesham-barons-tgs
    last_event_notification: 2026-11-20
    description: Sunday games in Evesham.
    locations:
      wallace-house:
        name: Wallace House Community Centre
        address: Oat Street, Evesham. WR11 4PJ
        lat: 52.09
        lng: -1.94
    events:
      recurring:
        - eventname: Blood on the Clocktower
          event_id: sunday-evesham-games-2027
          signup: https://example.test/book
          cost: £5
          startdate: 2027-01-10
          starttime: 1030
          endtime: 1530
          rrule: FREQ=WEEKLY;INTERVAL=2;BYDAY=SU;UNTIL=20270115T153000
          location: wallace-house
    ---
  MD

  csv_path = File.join(dir, "evesham.csv")
  File.write(csv_path, <<~CSV)
    Group name,Town,Event date,Start time,End time,Venue,Cost,Sign-up link
    Evesham Barons TGS,Evesham,2027-01-10,10:30,15:30,Wallace House Community Centre,£5,https://example.test/book
  CSV

  env = { "BOTC_CLUBS_DIR" => clubs_dir, "BOTC_NOTIFICATION_DATE" => "2026-12-25" }
  import = File.expand_path("import_google_form_events.rb", __dir__)
  out, err, status = Open3.capture3(env, "bundle", "exec", "ruby", import, "--csv", csv_path)
  check(status.success?, "covered recurring import exits 0 (#{err})")
  check(out.include?("already listed by a recurring series"), "reports the form date as covered by the series (#{out})")

  data = YAML.safe_load(File.read(club_path).split(/^---\s*$/, 3)[1], permitted_classes: [Date])
  check(data["last_event_notification"].to_s == "2026-12-25", "matching form date updates the group notification date")
  series = data.dig("events", "recurring", 0)
  check(series && series["rrule"].to_s.include?("UNTIL=20270219T153000"), "matching form date extends the recurring series by eight weeks")
  check(series && series["startdate"].to_s == "2027-01-10", "matching form date leaves the series start date unchanged")
  check(data.dig("events", "adhoc").nil?, "matching form date does not add a duplicate adhoc event")
end

if $failures.positive?
  warn "#{$failures} failure(s)"
  exit 1
end

puts "google form import tests passed"
