#!/usr/bin/env ruby
# frozen_string_literal: true

# Import or re-process monthly Google Form event submissions into club YAML.
# Safe to re-run: google-form events for the same group and date are updated
# in place. Discord, GitHub, and unmarked events are left unchanged.
#
# Usage:
#   ruby script/import_google_form_events.rb --csv path/to/january.csv
#   ruby script/import_google_form_events.rb --sheet URL [--gid GID]
#   ruby script/import_google_form_events.rb --month 2027-01
#   ruby script/import_google_form_events.rb --csv january.csv --dry-run

require "csv"
require "date"
require "optparse"
require "uri"
require "yaml"

require_relative "event_source"
require_relative "event_location"
require_relative "event_notification"
require_relative "recurrence_rules"

ROOT = File.expand_path("..", __dir__)
def clubs_dir
  ENV.fetch("BOTC_CLUBS_DIR", File.join(ROOT, "source", "_clubs"))
end

def sheets_path
  ENV.fetch("BOTC_GOOGLE_FORM_SHEETS", File.join(ROOT, "source", "_data", "google_form_sheets.yml"))
end
SOURCE_VALUE = "google-form"
STOPWORDS = %w[the a an and of at in by pub inn cafe bar club hotel centre center community social games game board cic].freeze

HEADER_ALIASES = {
  "group_id" => ["group_id", "group id", "club id"],
  "group_name" => ["group name", "group", "club name", "club", "name of group", "what is the name of your group"],
  "based_in" => ["based in", "town", "city", "town or city", "location town"],
  "eventname" => ["event name", "event", "eventname", "title"],
  "startdate" => ["event date", "date", "startdate", "start date", "when"],
  "starttime" => ["start time", "start", "starttime", "start time in a 24 hour clock"],
  "endtime" => ["end time", "end", "endtime", "finish time", "end time in a 24 hour clock"],
  "venue" => ["venue", "location", "location name", "venue name", "where"],
  "address" => ["address", "venue address", "location address"],
  "cost" => ["cost", "price", "ticket price", "entry"],
  "signup" => ["signup", "sign up", "sign-up", "sign-up link", "sign up link", "signup link", "ticket link", "tickets", "booking link", "booking", "url", "link"],
}.freeze

def usage_error(message)
  warn "ERROR: #{message}"
  exit 1
end

def normalise_header(value)
  value.to_s.strip.downcase.gsub(/[_-]+/, " ").gsub(/\s+/, " ")
end

def header_matches?(header, aliases)
  aliases.any? do |name|
    alias_key = normalise_header(name)
    header == alias_key || (alias_key.include?(" ") && header.start_with?("#{alias_key} "))
  end
end

def map_headers(headers)
  mapped = {}
  headers.each_with_index do |header, index|
    key = normalise_header(header)
    HEADER_ALIASES.each do |field, aliases|
      next if mapped.key?(field)
      mapped[field] = index if header_matches?(key, aliases)
    end
  end
  mapped
end

def cell(row, index)
  return "" if index.nil?

  row[index].to_s.strip
end

def parse_date(value)
  text = value.to_s.strip
  return nil if text.empty?

  [
    "%Y-%m-%d",
    "%d/%m/%Y",
    "%d-%m-%Y",
    "%d %B %Y",
    "%d %b %Y",
    "%B %d, %Y",
    "%Y/%m/%d",
  ].each do |fmt|
    begin
      return Date.strptime(text, fmt)
    rescue ArgumentError
      next
    end
  end

  Date.parse(text)
rescue ArgumentError
  nil
end

def parse_hhmm(value)
  text = value.to_s.strip.downcase
  return nil if text.empty?

  if (m = text.match(/\A(\d{1,2}):(\d{2})(?::\d{2})?\s*(am|pm)?\z/))
    hour = m[1].to_i
    min = m[2].to_i
    hour = convert_ampm(hour, m[3])
    return format("%02d%02d", hour, min)
  end

  if (m = text.match(/\A(\d{1,2})(?:\.(\d{2}))?\s*(am|pm)\z/))
    hour = convert_ampm(m[1].to_i, m[3])
    min = m[2].to_i
    return format("%02d%02d", hour, min)
  end

  digits = text.gsub(/[^\d]/, "")
  return digits.rjust(4, "0") if digits.length.between?(3, 4)
  return format("%02d00", digits.to_i) if digits.length.between?(1, 2)

  nil
end

def convert_ampm(hour, ampm)
  return hour if ampm.nil?
  return 0 if ampm == "am" && hour == 12
  return hour + 12 if ampm == "pm" && hour < 12

  hour
end

def normalise_text(value)
  value.to_s.downcase
       .tr("áàâäéèêëíìîïóòôöúùûüç", "aaaaeeeeiiiioooouuuuc")
       .gsub("&", " and ")
       .gsub(/[^a-z0-9]+/, " ")
       .gsub(/\s+/, " ")
       .strip
end

def compact_text(value)
  normalise_text(value).delete(" ")
end

def tokens(value)
  normalise_text(value).split.reject { |token| STOPWORDS.include?(token) || token.length < 2 }.map do |token|
    token.end_with?("s") && token.length > 4 ? token[0..-2] : token
  end
end

def phrase_contains?(haystack, needle)
  return false if haystack.empty? || needle.empty?

  " #{haystack} ".include?(" #{needle} ")
end

def towns_match?(club_town, form_town)
  club = normalise_text(club_town)
  form = normalise_text(form_town)
  return false if club.empty? || form.empty?
  return true if club == form

  club_tokens = club.split
  form_tokens = form.split
  (club_tokens - form_tokens).empty? || (form_tokens - club_tokens).empty?
end

def town_like_venue?(venue, town)
  form = normalise_text(venue)
  place = normalise_text(town)
  return true if form.empty?
  return false if place.empty?
  return true if form == place

  form.split == place.split
end

def uk_postcode(value)
  match = value.to_s.upcase.match(/\b([A-Z]{1,2}\d[A-Z\d]?\s*\d[A-Z]{2})\b/)
  match && match[1].gsub(/\s+/, "")
end

def venue_matches?(venue, address, loc, town = nil)
  return false unless loc.is_a?(Hash)

  form = normalise_text([venue, address].compact.join(" "))
  return false if form.empty?
  return false if town_like_venue?(venue, town) && address.to_s.strip.empty?

  name = normalise_text(loc["name"])
  loc_address = normalise_text(loc["address"])
  return true if !name.empty? && form == name
  return true if name.length >= 5 && compact_text(form).include?(compact_text(name))
  return true if form.length >= 5 && compact_text(name).include?(compact_text(form))
  return true if phrase_contains?(form, name) || phrase_contains?(name, form)

  address_like = form.match?(/\d/) || uk_postcode("#{venue} #{address}")
  if address_like && !loc_address.empty?
    return true if phrase_contains?(form, loc_address) || phrase_contains?(loc_address, form)
  end

  form_postcode = uk_postcode("#{venue} #{address}")
  loc_postcode = uk_postcode(loc["address"])
  return true if form_postcode && loc_postcode && form_postcode == loc_postcode

  town_tokens = tokens(town)
  form_tokens = tokens(form) - town_tokens
  name_tokens = tokens(name) - town_tokens
  return true if name_tokens.any? && (name_tokens - form_tokens).empty?
  return true if form_tokens.any? && (form_tokens - name_tokens).empty?

  false
end

def normalise_signup(value)
  text = value.to_s.strip
  return "" if text.empty?

  url = text[%r{https?://[^\s,]+}i]
  url ||= text[%r{(?:www\.)[^\s,]+}i]
  url ||= text[%r{(?:discord\.gg|facebook\.com|fb\.me|meetup\.com|eventbrite\.[^\s/]+)[^\s,]*}i]
  return "" unless url

  url = url.sub(/[).,;]+\z/, "")
  url = "https://#{url}" unless url.match?(/\Ahttps?:\/\//i)
  url
end

def fallback_signup(club)
  data = club[:data]
  %w[discord website meetup aftergame facebook].each do |key|
    value = data[key].to_s.strip
    return value unless value.empty?
  end

  %w[adhoc recurring].each do |kind|
    Array(data.dig("events", kind)).reverse_each do |ev|
      next unless ev.is_a?(Hash)

      value = ev["signup"].to_s.strip
      return value unless value.empty?
    end
  end

  ""
end

def normalise_cost(value)
  text = value.to_s.strip
  return "" if text.empty?
  return "Free" if text.match?(/\A0+(?:\.0+)?\z/)
  return "£#{text.sub(/\.0+\z/, '')}" if text.match?(/\A\d+(?:\.\d+)?\z/)

  text.sub(/£(\d+)\.00\b/, '£\1')
end

def signup_keys(value)
  text = value.to_s.downcase
  keys = []
  shared_hosts = %w[eventbrite.co.uk eventbrite.com meetup.com facebook.com discord.com discord.gg docs.google.com forms.gle bit.ly aftergame.app]
  text.scan(%r{https?://([^/\s]+)(/[^\s?#]*)?}i) do |host, path|
    host = host.sub(/\Awww\./, "")
    keys << host unless shared_hosts.include?(host)
    first = path.to_s.split("/").reject(&:empty?).first
    keys << "#{host}/#{first.downcase}" if first
  end
  text.scan(%r{discord\.gg/([a-z0-9]+)}i) { |code| keys << "discord:#{code[0]}" }
  text.scan(%r{discord\.com/invite/([a-z0-9]+)}i) { |code| keys << "discord:#{code[0]}" }
  keys.uniq
end

def club_signup_keys(club)
  data = club[:data]
  values = %w[website meetup facebook discord aftergame instagram].map { |key| data[key] }
  %w[recurring adhoc special].each do |kind|
    Array(data.dig("events", kind)).each do |ev|
      values << ev["signup"] if ev.is_a?(Hash)
    end
  end
  values.flat_map { |value| signup_keys(value) }.uniq
end

def sheet_csv_url(url, gid)
  text = url.to_s.strip
  usage_error("sheet URL is required") if text.empty?

  if text.include?("/export?")
    return text
  end

  id = text[%r{/spreadsheets/d/([a-zA-Z0-9_-]+)}, 1]
  usage_error("could not parse spreadsheet id from #{url.inspect}") unless id

  sheet_gid = gid.to_s.strip
  sheet_gid = text[/[?#&]gid=(\d+)/, 1] if sheet_gid.empty?
  sheet_gid = "0" if sheet_gid.to_s.empty?

  "https://docs.google.com/spreadsheets/d/#{id}/export?format=csv&gid=#{sheet_gid}"
end

def fetch_csv(url)
  require "net/http"
  uri = URI.parse(url)
  response = Net::HTTP.get_response(uri)
  if response.is_a?(Net::HTTPRedirection)
    location = response["location"].to_s
    if location.include?("accounts.google.com") || location.include?("ServiceLogin")
      usage_error("spreadsheet requires Google sign-in; export the tab as CSV and pass --csv")
    end
    return fetch_csv(location)
  end

  if %w[401 403].include?(response.code)
    usage_error("spreadsheet requires Google sign-in or is not shared; export the tab as CSV and pass --csv")
  end

  unless response.is_a?(Net::HTTPSuccess)
    usage_error("failed to download CSV (HTTP #{response.code}) from #{url}")
  end

  body = response.body.to_s
  if body.lstrip.start_with?("<!DOCTYPE html", "<html")
    usage_error("spreadsheet did not return CSV (sign-in or sharing may be required); export the tab and pass --csv")
  end

  body
end

def load_sheet_config(month)
  path = sheets_path
  usage_error("#{path} not found") unless File.exist?(path)

  data = YAML.safe_load(File.read(path))
  sheets = data.is_a?(Hash) ? data["sheets"] : nil
  usage_error("google_form_sheets.yml must contain a sheets list") unless sheets.is_a?(Array)

  entry = sheets.find { |row| row.is_a?(Hash) && row["month"].to_s == month }
  usage_error("no sheet configured for month #{month}") unless entry

  entry
end

def extract_frontmatter(content)
  return nil unless content.match?(/\A---\s*\n/)

  parts = content.split(/^---\s*$/, 3)
  return nil if parts.length < 3

  [parts[1], YAML.safe_load(parts[1], permitted_classes: [Date])]
rescue Psych::SyntaxError
  nil
end

def load_clubs
  Dir.glob(File.join(clubs_dir, "*.md")).sort.map do |path|
    parsed = extract_frontmatter(File.read(path))
    next unless parsed

    _yaml, data = parsed
    next unless data.is_a?(Hash)

    slug = File.basename(path, ".md")
    group_id = data["group_id"].to_s.strip
    group_id = slug if group_id.empty?
    {
      path: path,
      slug: slug,
      group_id: group_id,
      name: data["name"].to_s.strip,
      based_in: data["based_in"].to_s.strip,
      data: data,
    }
  end.compact
end

def club_locations(club)
  locations = []
  hash = club[:data]["locations"]
  if hash.is_a?(Hash)
    hash.each do |key, loc|
      locations << { key: key.to_s, loc: loc } if loc.is_a?(Hash)
    end
  end

  %w[recurring adhoc special].each do |kind|
    Array(club[:data].dig("events", kind)).each do |ev|
      next unless ev.is_a?(Hash) && ev["location"].is_a?(Hash)

      locations << { key: nil, loc: ev["location"] }
    end
  end

  locations.uniq { |item| [normalise_text(item[:loc]["name"]), normalise_text(item[:loc]["address"])] }
end

def matching_locations(club, venue, address)
  club_locations(club).select { |item| venue_matches?(venue, address, item[:loc], club[:based_in]) }
end

def find_club(clubs, row)
  group_id = row["group_id"].to_s.strip
  unless group_id.empty?
    matches = clubs.select { |club| club[:group_id] == group_id || club[:slug] == group_id }
    return matches.first if matches.size == 1
    return [:ambiguous, matches] if matches.size > 1
  end

  name = row["group_name"].to_s.strip
  town = row["based_in"].to_s.strip
  venue = row["venue"].to_s.strip
  address = row["address"].to_s.strip
  signup = normalise_signup(row["signup"])

  candidates = clubs.select do |club|
    name_ok = name.empty? || normalise_text(club[:name]) == normalise_text(name)
    town_ok = town.empty? || towns_match?(club[:based_in], town)
    name_ok && town_ok && (!name.empty? || !town.empty?)
  end

  if candidates.empty? && !venue.empty?
    venue_hits = clubs.select { |club| matching_locations(club, venue, address).any? }
    return venue_hits.first if venue_hits.size == 1
    return [:ambiguous, venue_hits] if venue_hits.size > 1
  end

  venue_hits = candidates.select { |club| matching_locations(club, venue, address).any? }
  return venue_hits.first if venue_hits.size == 1
  return [:ambiguous, venue_hits] if venue_hits.size > 1

  form_keys = signup_keys(signup)
  unless form_keys.empty?
    signup_hits = candidates.select { |club| (club_signup_keys(club) & form_keys).any? }
    return signup_hits.first if signup_hits.size == 1
  end

  return candidates.first if candidates.size == 1
  return [:ambiguous, candidates] if candidates.size > 1

  nil
end

def unconfirmed_venue(venue, address)
  match = "#{venue} #{address}".match(/\b(tba|tbc)\b/i)
  match && match[1].downcase
end

def find_location(club, venue, address, town)
  unconfirmed = unconfirmed_venue(venue, address)
  return { key: unconfirmed } if unconfirmed

  matches = matching_locations(club, venue, address)
  return matches.first if matches.size == 1
  return [:ambiguous, matches] if matches.size > 1

  locations = club_locations(club)
  return locations.first if locations.size == 1 && town_like_venue?(venue, town)

  nil
end

def detect_list_indent(yaml_text)
  adhoc = yaml_text[/^  adhoc:\s*\n(.*?)(?=^  [a-z]|\z)/m, 1].to_s
  sample = adhoc.empty? ? yaml_text : adhoc
  if sample.match?(/^    - eventname:/) || sample.match?(/^    - special_event_id:/)
    { dash: "    ", field: "      " }
  else
    { dash: "  ", field: "    " }
  end
end

def yaml_quote(value)
  text = value.to_s
  return '""' if text.empty?
  return text if text.match?(/\A[A-Za-z0-9£$€.:\/?#\[\]@!$&'()*+,;=%_-]+\z/) && !text.match?(/\A\d+\z/)

  text.inspect
end

def yaml_scalar(value)
  return value.to_s if value.is_a?(Numeric)

  yaml_quote(value)
end

def adhoc_block(indent, event)
  dash = indent[:dash]
  field = indent[:field]
  lines = []
  lines << "#{dash}- eventname: #{yaml_quote(event['eventname'])}"
  lines << "#{field}special_event_id: #{event['special_event_id']}"
  lines << "#{field}signup: #{yaml_quote(event['signup'])}" unless event["signup"].to_s.empty?
  lines << "#{field}cost: #{yaml_quote(event['cost'])}" unless event["cost"].to_s.empty?
  lines << "#{field}startdate: #{event['startdate']}"
  lines << "#{field}starttime: #{event['starttime']}"
  lines << "#{field}endtime: #{event['endtime']}" unless event["endtime"].to_s.empty?
  if event["location"].is_a?(Hash)
    lines << "#{field}location:"
    %w[name address lat lng].each do |key|
      next if event["location"][key].nil?

      lines << "#{field}  #{key}: #{yaml_scalar(event['location'][key])}"
    end
  else
    lines << "#{field}location: #{event['location']}"
  end
  lines << "#{field}source: #{SOURCE_VALUE}"
  lines.join("\n")
end

def event_blocks(yaml_text)
  lines = yaml_text.lines
  starts = []
  lines.each_with_index do |line, index|
    starts << index if line.match?(/^\s*-\s+eventname:/) || line.match?(/^\s*-\s+special_event_id:/)
  end
  starts.each_with_index.map do |start, i|
    finish = i + 1 < starts.size ? starts[i + 1] : lines.size
    ((start + 1)...finish).each do |index|
      if lines[index].match?(/^  [a-z]/) || lines[index].match?(/^---\s*$/)
        finish = index
        break
      end
    end
    { start: start, finish: finish, text: lines[start...finish].join }
  end
end

def block_field(block_text, field)
  match = block_text.match(/^\s*(?:-\s+)?#{Regexp.escape(field)}:\s*(.*)$/)
  return "" unless match

  match[1].to_s.strip.gsub(/\A['"]|['"]\z/, "")
end

def replace_or_insert_field(block_text, field, value, indent)
  rendered = "#{indent}#{field}: #{value}"
  if block_text.match?(/^\s*-\s+#{Regexp.escape(field)}:\s*/)
    block_text.sub(/^(\s*-\s+)#{Regexp.escape(field)}:\s*.*$/, "\\1#{field}: #{value}")
  elsif block_text.match?(/^\s*#{Regexp.escape(field)}:\s*/)
    block_text.sub(/^\s*#{Regexp.escape(field)}:\s*.*$/, rendered)
  else
    block_text.sub(/\n?\z/, "\n#{rendered}\n")
  end
end

def replace_location(block_text, existing, desired, indent)
  if desired.is_a?(Hash)
    return block_text unless EventLocation.unconfirmed?(existing)

    lines = ["#{indent}location:"]
    %w[name address lat lng].each do |key|
      lines << "#{indent}  #{key}: #{yaml_scalar(desired[key])}" unless desired[key].nil?
    end
    return block_text.sub(/^[ \t]*location:.*$/) { lines.join("\n") }
  end

  block_text = block_text.sub(/^([ \t]*)location:[ \t]*\n(?:\1[ \t]+.*\n?)+/, "\\1location:\n") if existing.is_a?(Hash)
  replace_or_insert_field(block_text, "location", desired, indent)
end

def parse_event_date(value)
  return value if value.is_a?(Date)

  Date.parse(value.to_s)
rescue ArgumentError
  nil
end

def find_existing_event(data, startdate)
  events = data.dig("events", "adhoc")
  return nil unless events.is_a?(Array)

  events.find do |ev|
    next unless ev.is_a?(Hash)

    parse_event_date(ev["startdate"]) == startdate
  end
end

def existing_special_event_ids(data)
  Array(data.dig("events", "adhoc")).filter_map do |ev|
    ev["special_event_id"].to_s.strip if ev.is_a?(Hash)
  end
end

def unique_special_event_id(data, startdate)
  base = "blood-on-the-clocktower-#{startdate.strftime('%Y%m%d')}"
  ids = existing_special_event_ids(data)
  return base unless ids.include?(base)

  suffix = 2
  loop do
    candidate = "#{base}-#{suffix}"
    return candidate unless ids.include?(candidate)

    suffix += 1
  end
end

def recurring_covers?(club, startdate)
  recurring = club[:data].dig("events", "recurring")
  return false unless recurring.is_a?(Array)

  range_start = RecurrenceRules::TZ.local_time(startdate.year, startdate.month, startdate.day, 0, 0, 0)
  range_end = range_start + 86_400
  recurring.any? do |ev|
    next false unless ev.is_a?(Hash)

    rrule = ev["rrule"].to_s.strip
    next false if rrule.empty?

    occurrences = RecurrenceRules.expand_recurrence(
      ev["startdate"], ev["starttime"], ev["endtime"], rrule, range_start, range_end, exrule: ev["exrule"]
    )
    occurrences = RecurrenceRules.apply_exdates(occurrences, ev["exdate"])
    occurrences.any? do |start_t, _end_t|
      Date.new(start_t.year, start_t.month, start_t.day) == startdate
    end
  end
end

def append_adhoc(content, block)
  unless content.match?(/^  adhoc:/)
    if content.match?(/^events:\s*$/)
      content = content.sub(/^events:\s*$/, "events:\n  adhoc:")
    else
      content = content.sub(/\n---\s*\z/, "\n  adhoc:\n---\n")
    end
  end

  lines = content.lines
  adhoc_index = lines.index { |line| line.match?(/^  adhoc:\s*$/) }
  if adhoc_index
    insert_at = adhoc_index + 1
    while insert_at < lines.size
      line = lines[insert_at]
      break if line.match?(/^  [a-z]/) || line.match?(/^---\s*$/)

      insert_at += 1
    end
    lines.insert(insert_at, "#{block}\n")
    return lines.join
  end

  content.sub(/\n---\s*\z/, "\n#{block}\n---\n")
end

def set_cleanup_flag(content, startdate)
  return content unless startdate > Date.new(2026, 12, 31)
  return content.sub(/^display_2026_cleanup_message:\s*.*$/, "display_2026_cleanup_message: false") if content.match?(/^display_2026_cleanup_message:/)

  content.sub(/\A---\n/, "---\ndisplay_2026_cleanup_message: false\n")
end

def process_row(clubs, mapped, raw, report, dry_run, seen)
  row = {}
  mapped.each { |field, index| row[field] = cell(raw, index) }

  startdate = parse_date(row["startdate"])
  unless startdate
    report[:skipped] << "missing or invalid date: #{raw.inspect}"
    return
  end

  starttime = parse_hhmm(row["starttime"])
  unless starttime
    report[:skipped] << "#{startdate}: missing or invalid start time for #{row['based_in']}"
    return
  end

  club = find_club(clubs, row)
  if club.nil?
    report[:unmatched] << "#{startdate}: no group match for #{row['group_name'].inspect} / #{row['based_in'].inspect} / #{row['venue'].inspect}"
    return
  end
  if club.is_a?(Array) && club.first == :ambiguous
    names = club.last.map { |c| c[:slug] }.join(", ")
    report[:unmatched] << "#{startdate}: ambiguous group match (#{names}) for #{row['based_in'].inspect} / #{row['venue'].inspect}"
    return
  end

  location = find_location(club, row["venue"], row["address"], row["based_in"])
  if location.nil?
    report[:unmatched] << "#{club[:slug]} #{startdate}: no matching location for venue #{row['venue'].inspect}"
    return
  end
  if location.is_a?(Array) && location.first == :ambiguous
    report[:unmatched] << "#{club[:slug]} #{startdate}: ambiguous location for venue #{row['venue'].inspect}"
    return
  end

  seen_key = [club[:slug], startdate, starttime]
  if seen[seen_key]
    report[:unchanged] << "#{club[:slug]} #{startdate}: duplicate form row"
    return
  end
  seen[seen_key] = true

  if recurring_covers?(club, startdate)
    report[:covered] << "#{club[:slug]} #{startdate}: already listed by a recurring series"
    report[:touched][club[:path]] = club
    return
  end

  eventname = row["eventname"].to_s.strip
  eventname = "Blood on the Clocktower" if eventname.empty?
  endtime = parse_hhmm(row["endtime"])
  location_value = location[:key] || location[:loc]
  desired = {
    "eventname" => eventname,
    "special_event_id" => unique_special_event_id(club[:data], startdate),
    "signup" => normalise_signup(row["signup"]).then { |value| value.empty? ? fallback_signup(club) : value },
    "cost" => normalise_cost(row["cost"]),
    "startdate" => startdate.iso8601,
    "starttime" => starttime,
    "endtime" => endtime,
    "location" => location_value,
    "source" => SOURCE_VALUE,
  }

  existing = find_existing_event(club[:data], startdate)
  content = File.read(club[:path])
  parsed = extract_frontmatter(content)
  yaml_text = parsed[0]
  indent = detect_list_indent(yaml_text)

  if existing
    existing_source = existing["source"].to_s.strip
    if existing_source != SOURCE_VALUE
      report[:conflicts] << "#{club[:slug]} #{startdate}: existing event source is #{existing_source.empty? ? 'unknown' : existing_source}; left unchanged"
      report[:touched][club[:path]] = club
      return
    end

    blocks = event_blocks(yaml_text)
    block = blocks.find { |b| block_field(b[:text], "special_event_id") == existing["special_event_id"].to_s }
    unless block
      report[:skipped] << "#{club[:slug]} #{startdate}: could not locate YAML block to update"
      return
    end

    updated = block[:text]
    updated = replace_or_insert_field(updated, "eventname", yaml_quote(desired["eventname"]), indent[:field])
    updated = replace_or_insert_field(updated, "signup", yaml_quote(desired["signup"]), indent[:field]) unless desired["signup"].empty?
    updated = replace_or_insert_field(updated, "cost", yaml_quote(desired["cost"]), indent[:field]) unless desired["cost"].empty?
    updated = replace_or_insert_field(updated, "starttime", desired["starttime"], indent[:field])
    updated = replace_or_insert_field(updated, "endtime", desired["endtime"], indent[:field]) if desired["endtime"]
    updated = replace_location(updated, existing["location"], desired["location"], indent[:field])
    updated = replace_or_insert_field(updated, "source", SOURCE_VALUE, indent[:field])

    if updated == block[:text]
      report[:unchanged] << "#{club[:slug]} #{startdate}"
      report[:touched][club[:path]] = club
      return
    end

    new_yaml = yaml_text.sub(block[:text], updated)
    new_content = content.sub(yaml_text, new_yaml)
    new_content = set_cleanup_flag(new_content, startdate)
    File.write(club[:path], new_content) unless dry_run
    club[:data] = extract_frontmatter(new_content)[1]
    report[:updated] << "#{club[:slug]} #{startdate}"
    report[:touched][club[:path]] = club
    return
  end

  block = adhoc_block(indent, desired)
  new_content = append_adhoc(content, block)
  new_content = set_cleanup_flag(new_content, startdate)
  File.write(club[:path], new_content) unless dry_run
  club[:data] = extract_frontmatter(new_content)[1]
  report[:added] << "#{club[:slug]} #{startdate}"
  report[:touched][club[:path]] = club
end

def notification_date
  raw = ENV["BOTC_NOTIFICATION_DATE"].to_s.strip
  parsed = EventNotification.parse_date(raw)
  return parsed if parsed

  RecurrenceRules::TZ.now.to_date
end

def refresh_touched_clubs(report, dry_run)
  date = notification_date
  report[:touched].each_value do |club|
    content = File.read(club[:path])
    updated = EventNotification.apply_to_club_content(content, date)
    next if updated == content

    File.write(club[:path], updated) unless dry_run
    club[:data] = extract_frontmatter(updated)[1]
    report[:extended] << "#{club[:slug]}: last_event_notification #{date.iso8601}"
  end
end

def parse_args(argv)
  options = { dry_run: false }
  parser = OptionParser.new do |opts|
    opts.banner = "Usage: ruby script/import_google_form_events.rb [--csv FILE | --sheet URL | --month YYYY-MM] [--gid GID] [--dry-run]"
    opts.on("--csv FILE", "Local CSV export of the monthly form responses") { |v| options[:csv] = v }
    opts.on("--sheet URL", "Google Sheets URL for this month's responses") { |v| options[:sheet] = v }
    opts.on("--gid GID", "Sheet tab gid when using --sheet or --month") { |v| options[:gid] = v }
    opts.on("--month MONTH", "Load the stored CSV or sheet URL from source/_data/google_form_sheets.yml") { |v| options[:month] = v }
    opts.on("--dry-run", "Report changes without writing club files") { options[:dry_run] = true }
  end
  parser.parse!(argv)
  options
end

def load_csv_text(options)
  if options[:csv]
    path = options[:csv]
    usage_error("CSV not found: #{path}") unless File.exist?(path)
    return File.read(path)
  end

  if options[:month]
    entry = load_sheet_config(options[:month])
    csv_rel = entry["csv"].to_s.strip
    unless csv_rel.empty?
      csv_path = File.expand_path(csv_rel, ROOT)
      return File.read(csv_path) if File.exist?(csv_path)
    end
    options[:sheet] ||= entry["url"]
    options[:gid] ||= entry["gid"]
  end

  usage_error("pass --csv, --sheet, or --month") if options[:sheet].to_s.strip.empty?

  fetch_csv(sheet_csv_url(options[:sheet], options[:gid]))
end

def main(argv)
  options = parse_args(argv)
  csv_text = load_csv_text(options)
  table = CSV.parse(csv_text)
  usage_error("CSV is empty") if table.empty?

  headers = table.shift
  mapped = map_headers(headers)
  usage_error("CSV needs a date column (event date / date / startdate)") unless mapped["startdate"]
  usage_error("CSV needs a start time column") unless mapped["starttime"]
  unless mapped["group_id"] || mapped["group_name"] || mapped["based_in"]
    usage_error("CSV needs a group name, group_id, or town column")
  end

  clubs = load_clubs
  report = { added: [], updated: [], unchanged: [], covered: [], conflicts: [], unmatched: [], skipped: [], extended: [], touched: {} }
  seen = {}

  table.each do |raw|
    next if raw.all? { |value| value.to_s.strip.empty? }

    process_row(clubs, mapped, raw, report, options[:dry_run], seen)
  end

  refresh_touched_clubs(report, options[:dry_run])

  puts(options[:dry_run] ? "Dry run — no files written." : "Import complete.")
  %i[added updated unchanged covered extended conflicts unmatched skipped].each do |key|
    puts "#{key}: #{report[key].size}"
    report[key].each { |line| puts "  - #{line}" }
  end

  exit 1 if report[:unmatched].any? || report[:skipped].any?
end

main(ARGV) if __FILE__ == $PROGRAM_NAME
