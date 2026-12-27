#!/usr/bin/env ruby
# frozen_string_literal: true

# Generates _data/rendered_events.json from events.recurring and events.adhoc in _clubs/*.md.
# Run before Jekyll build (e.g. in deploy workflow or locally before jekyll serve).
# Uses Europe/London for all times. Output is used by the club layout and
# the all-upcoming events page. Recurring occurrences are expanded only within
# LOOKAHEAD_DAYS; adhoc rows are included for any future startdate in YAML.
# The combined ICS feed is built by script/generate_calendar_ics.rb (canonical UIDs
# from group_id + event_id / special_event_id).

require "date"
require "json"
require "icalendar"
require "set"
require "time"
require "ice_cube"
require "icalendar/recurrence"
require "tzinfo"
require "yaml"

require_relative "recurrence_rules"
require_relative "event_source"
require_relative "event_location"
require_relative "event_notification"

SITE_URL = "https://botc-events.uk"

TZ = RecurrenceRules::TZ
# Recurring RRULE expansion window only. Adhoc dates are explicit listings (like
# special events) and include any future startdate regardless of how far ahead.
LOOKAHEAD_DAYS = RecurrenceRules::LOOKAHEAD_DAYS
UPCOMING_PER_CLUB = 6
EARTH_RADIUS_M = 6_371_000

DAY_ORDER = %w[Monday Tuesday Wednesday Thursday Friday Saturday Sunday].freeze

def parking_distance_rank(pv)
  return Float::INFINITY unless pv.is_a?(Hash)
  return pv["distance_from_venue_m"].to_i unless pv["distance_from_venue_m"].nil?
  return 0 if pv["onsite"] == true

  Float::INFINITY
end

def sort_parking_closest_first(parking)
  parking.each_with_index.sort_by { |pv, index| [parking_distance_rank(pv), index] }.map(&:first)
end

def haversine_distance_m(lat1, lng1, lat2, lng2)
  lat1_rad = lat1.to_f * Math::PI / 180.0
  lng1_rad = lng1.to_f * Math::PI / 180.0
  lat2_rad = lat2.to_f * Math::PI / 180.0
  lng2_rad = lng2.to_f * Math::PI / 180.0

  dlat = lat2_rad - lat1_rad
  dlng = lng2_rad - lng1_rad

  a = Math.sin(dlat / 2)**2 + Math.cos(lat1_rad) * Math.cos(lat2_rad) * Math.sin(dlng / 2)**2
  c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
  EARTH_RADIUS_M * c
end

# Day-of-week pills for future occurrences only (Europe/London).
# Empty when a club has no upcoming events in the lookahead window.
def event_days_from_upcoming(occurrences)
  days = Set.new
  (occurrences || []).each do |occ|
    t = occ["start_time"]
    next unless t.is_a?(String) && !t.empty?

    local = TZ.to_local(Time.iso8601(t))
    days << local.strftime("%A")
  end
  days.to_a.sort_by { |d| DAY_ORDER.index(d) || 99 }
end

CLEANUP_UNTIL_DATE = Date.new(2026, 12, 31)
CLEANUP_LABEL = { "slug" => "2026-discord-cleanup", "label" => "2026 Discord Cleanup" }.freeze

def cleanup_until_2026?(rrule)
  match = rrule.to_s.match(/UNTIL=(\d{8})T\d{6}/)
  return false unless match

  Date.strptime(match[1], "%Y%m%d") == CLEANUP_UNTIL_DATE
end

# The 31 December 2026 cutoff is a listing reset, not a group closing.
# Drop that UNTIL from the displayed frequency whenever the group has
# display_2026_cleanup_message, whether it is true or false.
def rrule_for_frequency(rrule, hide_cleanup_until:)
  rule = rrule.to_s.strip
  return rule unless hide_cleanup_until && cleanup_until_2026?(rule)

  rule.gsub(/;UNTIL=\d{8}T\d{6}/, "").sub(/\AUNTIL=\d{8}T\d{6};?/, "")
end

ORDINAL_WEEKDAY = /
  (?:\d+(?:st|nd|rd|th)|last)
  \s
  (?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)
/x

def join_ordinals(ordinals)
  return ordinals[0] if ordinals.length == 1
  return "#{ordinals[0]} and #{ordinals[1]}" if ordinals.length == 2

  "#{ordinals[0..-2].join(", ")}, and #{ordinals[-1]}"
end

# "2nd Tuesday and 3rd Tuesday and 4th Tuesday" -> "2nd, 3rd, and 4th Tuesday".
# Different weekdays stay separate.
def compact_same_weekday(frequency)
  frequency.gsub(/on the (#{ORDINAL_WEEKDAY}(?: and #{ORDINAL_WEEKDAY})+)/) do
    pairs = Regexp.last_match(1).scan(/((?:\d+(?:st|nd|rd|th)|last)) (Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)/)
    grouped = {}
    order = []
    pairs.each do |ordinal, day|
      order << day unless grouped.key?(day)
      (grouped[day] ||= []) << ordinal
    end
    phrases = order.map { |day| "#{join_ordinals(grouped[day])} #{day}" }
    "on the #{phrases.join(" and ")}"
  end
end

def rrule_to_frequency(rrule)
  return nil unless rrule.is_a?(String) && !rrule.strip.empty?

  compact_same_weekday(IceCube::Rule.from_ical(rrule).to_s)
rescue ArgumentError, StandardError
  nil
end

def parse_hhmm(val)
  RecurrenceRules.parse_hhmm(val)
end

def collect_upcoming(recurring_list, now, range_end, limit: nil, slug: nil, group_id: nil, cleanup_key: false, cleanup_message: false, notification_date: nil)
  all = []

  recurring_list.each do |ev|
    eventname = ev["eventname"]
    rrule = ev["rrule"]
    next unless eventname.is_a?(String) && rrule.is_a?(String) && !rrule.strip.empty?

    rrule = EventNotification.cap_rrule(rrule, ev["endtime"], notification_date)
    hide_cleanup_until = cleanup_key && cleanup_until_2026?(rrule)
    frequency_rule = rrule_for_frequency(rrule, hide_cleanup_until: hide_cleanup_until)
    frequency_rule = EventNotification.strip_until(frequency_rule) if EventNotification.rolling_until?(rrule, notification_date)
    frequency = rrule_to_frequency(frequency_rule)
    if frequency.nil?
      context = slug ? " (#{slug}, event: #{eventname})" : " (event: #{eventname})"
      warn "Could not generate user-friendly frequency for RRULE#{context}: #{rrule}"
    end

    exrule = ev["exrule"].to_s.strip
    exrule = nil if exrule.empty?
    RecurrenceRules.validate_exrule!(exrule, slug: slug, eventname: eventname) if exrule

    exdates = ev["exdate"]
    exdates = nil unless exdates.is_a?(Array) && exdates.any?

    startdate = ev["startdate"]
    starttime = ev["starttime"]
    endtime = ev["endtime"]
    location = ev["location"].is_a?(Hash) || EventLocation.unconfirmed?(ev["location"]) ? ev["location"] : {}
    start_date = startdate.is_a?(Date) ? startdate : Date.parse(startdate.to_s)

    occurrences = RecurrenceRules.expand_recurrence(
      start_date, starttime, endtime, rrule, now, range_end, exrule: exrule
    )
    occurrences = RecurrenceRules.apply_exdates(occurrences, exdates) if exdates

    signup = ev["signup"].to_s.strip
    signup = nil if signup.empty?

    cost = ev["cost"].to_s.strip
    cost = nil if cost.empty?

    eid = ev["event_id"].to_s.strip
    if eid.empty?
      ctx = slug ? " (#{slug}, event: #{eventname})" : " (event: #{eventname})"
      warn "Missing event_id#{ctx}"
      exit 1
    end

    gid = group_id.to_s.strip
    if gid.empty?
      warn "Missing group_id for recurring event#{slug ? " (#{slug})" : ""}"
      exit 1
    end

    source = ev["source"].to_s.strip
    source = nil if source.empty?

    occurrences.each do |start_t, end_t|
      next if start_t < now
      occ = {
        "eventname" => eventname,
        "start_time" => start_t.iso8601,
        "end_time" => end_t&.iso8601,
        "location" => location,
        "group_id" => gid,
        "event_id" => eid,
        "rrule" => rrule,
        "recurrence_startdate" => start_date.iso8601,
      }
      occ["source"] = source if source
      occ["exrule"] = exrule if exrule
      occ["exdate"] = exdates if exdates
      occ["frequency"] = frequency if frequency
      occ["labels"] = [CLEANUP_LABEL] if cleanup_message && cleanup_until_2026?(rrule)
      occ["labels"] = (occ["labels"] || []) + [EventLocation::UNCONFIRMED_LABEL] if EventLocation.unconfirmed?(location)
      occ["signup"] = signup if signup
      occ["cost"] = cost if cost
      all << occ
    end
  end

  all.sort_by! { |o| o["start_time"] }
  all = all.take(limit) if limit
  all
end

def collect_adhoc(adhoc_list, now, slug: nil, group_id: nil)
  return [] unless adhoc_list.is_a?(Array)

  all = []
  adhoc_list.each do |ev|
    eventname = ev["eventname"]
    next unless eventname.is_a?(String)

    startdate = ev["startdate"]
    starttime = ev["starttime"]
    endtime = ev["endtime"]
    location = ev["location"].is_a?(Hash) || EventLocation.unconfirmed?(ev["location"]) ? ev["location"] : {}

    start_date = startdate.is_a?(Date) ? startdate : Date.parse(startdate.to_s)
    shour, smin = parse_hhmm(starttime)
    ehour, emin = parse_hhmm(endtime) if endtime

    start_t = TZ.local_time(start_date.year, start_date.month, start_date.day, shour, smin, 0)
    end_t = if endtime
              TZ.local_time(start_date.year, start_date.month, start_date.day, ehour, emin, 0)
            end

    next if start_t < now

    sid = ev["special_event_id"].to_s.strip
    if sid.empty?
      ctx = slug ? " (#{slug}, event: #{eventname})" : " (event: #{eventname})"
      warn "Missing special_event_id#{ctx}"
      exit 1
    end

    gid = group_id.to_s.strip
    if gid.empty?
      warn "Missing group_id for adhoc event#{slug ? " (#{slug})" : ""}"
      exit 1
    end

    signup = ev["signup"].to_s.strip
    signup = nil if signup.empty?

    cost = ev["cost"].to_s.strip
    cost = nil if cost.empty?

    occ = {
      "eventname" => eventname,
      "start_time" => start_t.iso8601,
      "end_time" => end_t&.iso8601,
      "location" => location,
      "group_id" => gid,
      "special_event_id" => sid,
    }
    occ["labels"] = [EventLocation::UNCONFIRMED_LABEL] if EventLocation.unconfirmed?(location)
    occ["signup"] = signup if signup
    occ["cost"] = cost if cost
    source = ev["source"].to_s.strip
    occ["source"] = source unless source.empty?
    all << occ
  end

  all.sort_by! { |o| o["start_time"] }
  all
end

def extract_frontmatter(path)
  content = File.read(path)
  return nil unless content.match?(/\A---\s*\n/)
  parts = content.split(/^---\s*$/, 3)
  return nil if parts.length < 3
  YAML.safe_load(parts[1], permitted_classes: [Date])
rescue Psych::SyntaxError
  nil
end

def valid_lat_lng?(lat, lng)
  lat_f = Float(lat)
  lng_f = Float(lng)
  lat_f.finite? && lng_f.finite? &&
    lat_f >= -90 && lat_f <= 90 &&
    lng_f >= -180 && lng_f <= 180
rescue ArgumentError, TypeError
  false
end

def validate_event_location!(slug, eventname, loc)
  label = eventname.to_s.strip.empty? ? "(unnamed event)" : eventname
  return if EventLocation.unconfirmed?(loc)
  return if loc.is_a?(Hash) && valid_lat_lng?(loc["lat"], loc["lng"])

  warn "Invalid or missing lat/lng for #{slug} (#{label}): #{loc.inspect}"
  exit 1
end

# Venues from club YAML for the map / distance search. The map must show every
# meeting place even when a club has no upcoming events in the lookahead window.
def yaml_map_locations(locations_lookup)
  return [] unless locations_lookup.is_a?(Hash)

  locs = []
  locations_lookup.each_value do |loc|
    next unless loc.is_a?(Hash) && valid_lat_lng?(loc["lat"], loc["lng"])

    base = {
      "name" => loc["name"],
      "lat" => loc["lat"],
      "lng" => loc["lng"],
    }
    base["parking"] = loc["parking"] if loc["parking"].is_a?(Array) && !loc["parking"].empty?
    locs << base
  end
  locs.uniq { |l| [l["lat"].to_f.round(6), l["lng"].to_f.round(6)] }
end

# Union by rounded lat/lng; event-derived rows (parking enrichment) win over YAML.
def merge_map_locations(event_locs, yaml_locs)
  by_key = {}
  yaml_locs.each do |loc|
    k = [loc["lat"].to_f.round(6), loc["lng"].to_f.round(6)]
    by_key[k] = loc
  end
  event_locs.each do |loc|
    k = [loc["lat"].to_f.round(6), loc["lng"].to_f.round(6)]
    by_key[k] = loc
  end
  by_key.values
end

def main
  warn "Generating JSON file for events"
  root = File.expand_path("..", __dir__)
  clubs_dir = File.join(root, "source", "_clubs")
  data_dir = File.join(root, "source", "_data")
  out_path = File.join(data_dir, "rendered_events.json")

  Dir.mkdir(data_dir) unless Dir.exist?(data_dir)

  now = TZ.now
  range_end = now + (LOOKAHEAD_DAYS * 24 * 60 * 60)

  by_slug = {}
  all_upcoming = []

  Dir.glob(File.join(clubs_dir, "*.md")).sort.each do |path|
    slug = File.basename(path, ".md")
    data = extract_frontmatter(path)
    next unless data.is_a?(Hash)

    events = data["events"]
    next unless events.is_a?(Hash)

    recurring = events["recurring"]
    adhoc = events["adhoc"]
    next unless (recurring.is_a?(Array) && recurring.any?) || (adhoc.is_a?(Array) && adhoc.any?)

    club_name = data["name"].to_s

    locations_lookup = data["locations"].is_a?(Hash) ? data["locations"] : {}

    normalise_location = lambda do |ev|
      loc = ev["location"]
      if EventLocation.unconfirmed?(loc) && !locations_lookup.key?(loc)
        ev.merge("location" => EventLocation.normalise_unconfirmed(loc))
      elsif loc.is_a?(String)
        resolved = locations_lookup[loc]
        unless resolved.is_a?(Hash)
          warn "Unknown location '#{loc}' for #{slug} (#{club_name}) event '#{ev['eventname']}'"
          exit 1
        end
        ev.merge("location" => resolved)
      else
        ev
      end
    end

    normalised_recurring = (recurring || []).map { |ev| normalise_location.call(ev) }.compact
    normalised_adhoc = (adhoc || []).map { |ev| normalise_location.call(ev) }.compact

    (normalised_recurring + normalised_adhoc).each do |ev|
      validate_event_location!(slug, ev["eventname"], ev["location"])
    end

    group_id = data["group_id"].to_s.strip
    group_id = slug if group_id.empty?

    cleanup_key = data.key?("display_2026_cleanup_message")
    cleanup_message = data["display_2026_cleanup_message"] == true
    upcoming_recurring = collect_upcoming(
      normalised_recurring, now, range_end,
      slug: slug, group_id: group_id, cleanup_key: cleanup_key, cleanup_message: cleanup_message,
      notification_date: data[EventNotification::FIELD]
    )
    upcoming_adhoc = collect_adhoc(normalised_adhoc, now, slug: slug, group_id: group_id)
    full_upcoming = (upcoming_recurring + upcoming_adhoc).sort_by { |o| o["start_time"] }
    upcoming = full_upcoming.take(UPCOMING_PER_CLUB)
    yaml_locs = yaml_map_locations(locations_lookup)

    if full_upcoming.empty?
      next if yaml_locs.empty?

      by_slug[slug] = {
        "club_name" => club_name,
        "upcoming" => [],
        "upcoming_limited" => false,
        "upcoming_limit" => UPCOMING_PER_CLUB,
        "pills" => {
          "frequency" => [],
        },
        "locations" => yaml_locs,
        "event_days" => [],
      }
      next
    end

    upcoming_limited = full_upcoming.size > UPCOMING_PER_CLUB

    # Enrich parking entries with distance_from_venue_m (where possible)
    full_upcoming.each do |occ|
      loc = occ["location"]
      next unless loc.is_a?(Hash) && loc["lat"] && loc["lng"]
      next unless loc["parking"].is_a?(Array)

      venue_lat = loc["lat"].to_f
      venue_lng = loc["lng"].to_f

      loc["parking"] = sort_parking_closest_first(loc["parking"].map do |pv|
        next pv unless pv.is_a?(Hash) && pv["lat"] && pv["lng"]
        dist_m = haversine_distance_m(venue_lat, venue_lng, pv["lat"], pv["lng"])
        rounded_5m = (dist_m.to_f / 5).round * 5
        pv.merge("distance_from_venue_m" => rounded_5m.to_i)
      end)
    end

    frequency_pills = upcoming.map { |o| o["frequency"] }.compact.uniq
    event_days = event_days_from_upcoming(full_upcoming)

    event_unique_locations = upcoming
      .map { |o| o["location"] }
      .select { |loc| loc.is_a?(Hash) && loc["lat"] && loc["lng"] }
      .uniq { |loc| [loc["lat"], loc["lng"]] }
      .map do |loc|
        base = {
          "name" => loc["name"],
          "lat" => loc["lat"],
          "lng" => loc["lng"],
        }
        base["parking"] = loc["parking"] if loc["parking"].is_a?(Array) && !loc["parking"].empty?
        base
      end

    unique_locations = merge_map_locations(event_unique_locations, yaml_locs)

    by_slug[slug] = {
      "club_name" => club_name,
      "upcoming" => upcoming,
      "upcoming_limited" => upcoming_limited,
      "upcoming_limit" => UPCOMING_PER_CLUB,
      "pills" => {
        "frequency" => frequency_pills,
      },
      "locations" => unique_locations,
      "event_days" => event_days,
    }

    club_image = data["image"].to_s.strip
    club_image = nil if club_image.empty?

    based_in = data["based_in"].to_s.strip
    based_in = nil if based_in.empty?

    club_description = data["description"].to_s.strip
    club_description = nil if club_description.empty?

    full_upcoming.each do |occ|
      row = {
        "slug" => slug,
        "group_id" => occ["group_id"],
        "club_name" => club_name,
        "based_in" => based_in,
        "image" => club_image,
        "description" => club_description,
        "eventname" => occ["eventname"],
        "start_time" => occ["start_time"],
        "end_time" => occ["end_time"],
        "location" => occ["location"],
        "frequency" => occ["frequency"],
        "cost" => occ["cost"],
        "signup" => occ["signup"],
      }
      row["event_id"] = occ["event_id"] if occ["event_id"]
      row["special_event_id"] = occ["special_event_id"] if occ["special_event_id"]
      row["source"] = occ["source"] if occ["source"]
      row["labels"] = occ["labels"] if occ["labels"]
      row["rrule"] = occ["rrule"] if occ["rrule"]
      row["exrule"] = occ["exrule"] if occ["exrule"]
      row["exdate"] = occ["exdate"] if occ["exdate"]
      row["recurrence_startdate"] = occ["recurrence_startdate"] if occ["recurrence_startdate"]
      all_upcoming << row.compact
    end
  end

  all_upcoming.sort_by! { |o| o["start_time"] }

  payload = {
    "generated_at" => now.utc.iso8601,
    "by_slug" => by_slug,
    "all_upcoming" => all_upcoming,
  }

  File.write(out_path, JSON.pretty_generate(payload))
  warn "Wrote #{out_path} (#{by_slug.size} clubs, #{all_upcoming.size} events in all_upcoming)"
end

main if __FILE__ == $PROGRAM_NAME
