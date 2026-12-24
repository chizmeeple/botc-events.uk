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

ROOT = File.expand_path("..", __dir__)
def clubs_dir
  ENV.fetch("BOTC_CLUBS_DIR", File.join(ROOT, "source", "_clubs"))
end

def sheets_path
  ENV.fetch("BOTC_GOOGLE_FORM_SHEETS", File.join(ROOT, "source", "_data", "google_form_sheets.yml"))
end
SOURCE_VALUE = "google-form"

HEADER_ALIASES = {
  "group_id" => ["group_id", "group id", "club id"],
  "group_name" => ["group name", "group", "club name", "club", "name of group", "what is the name of your group"],
  "based_in" => ["based in", "town", "city", "town or city", "location town"],
  "eventname" => ["event name", "event", "eventname", "title"],
  "startdate" => ["event date", "date", "startdate", "start date", "when"],
  "starttime" => ["start time", "start", "starttime", "time"],
  "endtime" => ["end time", "end", "endtime", "finish time"],
  "venue" => ["venue", "location", "location name", "venue name", "where"],
  "address" => ["address", "venue address", "location address"],
  "cost" => ["cost", "price", "ticket price", "entry"],
  "signup" => ["signup", "sign up", "sign-up", "sign-up link", "signup link", "ticket link", "tickets", "booking link", "booking", "url", "link"],
}.freeze

def usage_error(message)
  warn "ERROR: #{message}"
  exit 1
end

def normalise_header(value)
  value.to_s.strip.downcase.gsub(/[_-]+/, " ").gsub(/\s+/, " ")
end

def map_headers(headers)
  mapped = {}
  headers.each_with_index do |header, index|
    key = normalise_header(header)
    HEADER_ALIASES.each do |field, aliases|
      next if mapped.key?(field)
      mapped[field] = index if aliases.map { |name| normalise_header(name) }.include?(key)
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

  if (m = text.match(/\A(\d{1,2}):(\d{2})\s*(am|pm)?\z/))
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

def find_club(clubs, row)
  group_id = row["group_id"].to_s.strip
  unless group_id.empty?
    matches = clubs.select { |club| club[:group_id] == group_id || club[:slug] == group_id }
    return matches.first if matches.size == 1
    return [:ambiguous, matches] if matches.size > 1
  end

  name = row["group_name"].to_s.strip.downcase
  town = row["based_in"].to_s.strip.downcase
  matches = clubs.select do |club|
    name_ok = name.empty? || club[:name].downcase == name
    town_ok = town.empty? || club[:based_in].downcase == town
    name_ok && town_ok && (!name.empty? || !town.empty?)
  end
  return matches.first if matches.size == 1
  return [:ambiguous, matches] if matches.size > 1

  nil
end

def find_location_key(club, venue, address)
  locations = club[:data]["locations"]
  return nil unless locations.is_a?(Hash) && locations.any?

  venue_text = venue.to_s.strip.downcase
  address_text = address.to_s.strip.downcase

  locations.each do |key, loc|
    next unless loc.is_a?(Hash)
    return key if !venue_text.empty? && (key.to_s.downcase == venue_text || loc["name"].to_s.strip.downcase == venue_text)
  end

  unless address_text.empty?
    locations.each do |key, loc|
      next unless loc.is_a?(Hash)
      loc_address = loc["address"].to_s.strip.downcase
      return key if !loc_address.empty? && (loc_address.include?(address_text) || address_text.include?(loc_address))
    end
  end

  return locations.keys.first if locations.size == 1 && venue_text.empty? && address_text.empty?

  nil
end

def detect_list_indent(yaml_text)
  if yaml_text.match?(/^  - eventname:/) || yaml_text.match?(/^  - special_event_id:/)
    { dash: "  ", field: "    " }
  else
    { dash: "    ", field: "      " }
  end
end

def yaml_quote(value)
  text = value.to_s
  return '""' if text.empty?
  return text if text.match?(/\A[A-Za-z0-9£$€.:\/?#\[\]@!$&'()*+,;=%_-]+\z/) && !text.match?(/\A\d+\z/)

  text.inspect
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
  lines << "#{field}location: #{event['location']}"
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
    { start: start, finish: finish, text: lines[start...finish].join }
  end
end

def block_field(block_text, field)
  match = block_text.match(/^\s*#{Regexp.escape(field)}:\s*(.*)$/)
  return "" unless match

  match[1].to_s.strip.gsub(/\A['"]|['"]\z/, "")
end

def replace_or_insert_field(block_text, field, value, indent)
  rendered = "#{indent}#{field}: #{value}"
  if block_text.match?(/^\s*#{Regexp.escape(field)}:\s*/)
    block_text.sub(/^\s*#{Regexp.escape(field)}:\s*.*$/, rendered)
  else
    block_text.sub(/\n?\z/, "\n#{rendered}\n")
  end
end

def find_existing_event(data, startdate)
  events = data.dig("events", "adhoc")
  return nil unless events.is_a?(Array)

  events.find do |ev|
    next unless ev.is_a?(Hash)

    date = ev["startdate"]
    date = Date.parse(date.to_s) unless date.is_a?(Date)
    date == startdate
  rescue ArgumentError
    false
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

  content.sub(/\n---\s*\z/, "\n#{block}\n---\n")
end

def set_cleanup_flag(content, startdate)
  return content unless startdate > Date.new(2026, 12, 31)
  return content.sub(/^display_2026_cleanup_message:\s*.*$/, "display_2026_cleanup_message: false") if content.match?(/^display_2026_cleanup_message:/)

  content.sub(/\A---\n/, "---\ndisplay_2026_cleanup_message: false\n")
end

def sort_needed?(data)
  adhoc = data.dig("events", "adhoc")
  return false unless adhoc.is_a?(Array)

  dates = adhoc.map { |ev| ev.is_a?(Hash) ? ev["startdate"].to_s : "" }
  dates != dates.sort
end

def process_row(clubs, mapped, raw, report, dry_run)
  row = {}
  mapped.each { |field, index| row[field] = cell(raw, index) }

  startdate = parse_date(row["startdate"])
  unless startdate
    report[:skipped] << "missing or invalid date: #{raw.inspect}"
    return
  end

  starttime = parse_hhmm(row["starttime"])
  unless starttime
    report[:skipped] << "#{startdate}: missing or invalid start time for #{row['group_name']}"
    return
  end

  club = find_club(clubs, row)
  if club.nil?
    report[:unmatched] << "#{startdate}: no group match for #{row['group_name'].inspect} / #{row['based_in'].inspect} / #{row['group_id'].inspect}"
    return
  end
  if club.is_a?(Array) && club.first == :ambiguous
    names = club.last.map { |c| c[:slug] }.join(", ")
    report[:unmatched] << "#{startdate}: ambiguous group match (#{names}) for #{row['group_name'].inspect}"
    return
  end

  location_key = find_location_key(club, row["venue"], row["address"])
  unless location_key
    report[:unmatched] << "#{club[:slug]} #{startdate}: no matching location for venue #{row['venue'].inspect}"
    return
  end

  eventname = row["eventname"].to_s.strip
  eventname = "Blood on the Clocktower" if eventname.empty?
  endtime = parse_hhmm(row["endtime"])
  desired = {
    "eventname" => eventname,
    "special_event_id" => "blood-on-the-clocktower-#{startdate.strftime('%Y%m%d')}",
    "signup" => row["signup"].to_s.strip,
    "cost" => row["cost"].to_s.strip,
    "startdate" => startdate.iso8601,
    "starttime" => starttime,
    "endtime" => endtime,
    "location" => location_key,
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
    updated = replace_or_insert_field(updated, "location", desired["location"], indent[:field])
    updated = replace_or_insert_field(updated, "source", SOURCE_VALUE, indent[:field])

    if updated == block[:text]
      report[:unchanged] << "#{club[:slug]} #{startdate}"
      return
    end

    new_yaml = yaml_text.sub(block[:text], updated)
    new_content = content.sub(yaml_text, new_yaml)
    new_content = set_cleanup_flag(new_content, startdate)
    File.write(club[:path], new_content) unless dry_run
    club[:data] = extract_frontmatter(new_content)[1]
    report[:updated] << "#{club[:slug]} #{startdate}"
    return
  end

  block = adhoc_block(indent, desired)
  new_content = append_adhoc(content, block)
  new_content = set_cleanup_flag(new_content, startdate)
  File.write(club[:path], new_content) unless dry_run
  club[:data] = extract_frontmatter(new_content)[1]
  report[:added] << "#{club[:slug]} #{startdate}"
end

def parse_args(argv)
  options = { dry_run: false }
  parser = OptionParser.new do |opts|
    opts.banner = "Usage: ruby script/import_google_form_events.rb [--csv FILE | --sheet URL | --month YYYY-MM] [--gid GID] [--dry-run]"
    opts.on("--csv FILE", "Local CSV export of the monthly form responses") { |v| options[:csv] = v }
    opts.on("--sheet URL", "Google Sheets URL for this month's responses") { |v| options[:sheet] = v }
    opts.on("--gid GID", "Sheet tab gid when using --sheet or --month") { |v| options[:gid] = v }
    opts.on("--month MONTH", "Load the sheet URL from source/_data/google_form_sheets.yml") { |v| options[:month] = v }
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
  report = { added: [], updated: [], unchanged: [], conflicts: [], unmatched: [], skipped: [] }

  table.each do |raw|
    next if raw.all? { |value| value.to_s.strip.empty? }

    process_row(clubs, mapped, raw, report, options[:dry_run])
  end

  puts(options[:dry_run] ? "Dry run — no files written." : "Import complete.")
  %i[added updated unchanged conflicts unmatched skipped].each do |key|
    puts "#{key}: #{report[key].size}"
    report[key].each { |line| puts "  - #{line}" }
  end

  exit 1 if report[:unmatched].any? || report[:skipped].any?
end

main(ARGV) if __FILE__ == $PROGRAM_NAME
