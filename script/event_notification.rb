# frozen_string_literal: true

# Group-level listing window for recurring series.
# last_event_notification is the date we last heard about the group's events.
# Recurring series stop eight weeks after that date, unless the series already
# has an earlier UNTIL.

require "date"

require_relative "recurrence_rules"

module EventNotification
  FIELD = "last_event_notification"
  WINDOW_DAYS = 56

  module_function

  def parse_date(value)
    return value if value.is_a?(Date)
    return nil if value.nil?

    text = value.to_s.strip
    return nil if text.empty?

    Date.iso8601(text)
  rescue ArgumentError
    nil
  end

  def window_end(notification_date)
    date = parse_date(notification_date)
    return nil unless date

    date + WINDOW_DAYS
  end

  def until_stamp(date, endtime)
    hour, min = RecurrenceRules.parse_hhmm(endtime)
    if endtime.to_s.strip.empty?
      hour = 23
      min = 59
    end
    format("%sT%02d%02d00", date.strftime("%Y%m%d"), hour, min)
  end

  def until_date(rrule)
    match = rrule.to_s.match(/UNTIL=(\d{8})T\d{6}/)
    return nil unless match

    Date.strptime(match[1], "%Y%m%d")
  rescue ArgumentError
    nil
  end

  def with_until(rrule, stamp)
    rule = rrule.to_s.strip
    return rule if rule.empty?

    if rule.match?(/UNTIL=\d{8}T\d{6}/)
      rule.sub(/UNTIL=\d{8}T\d{6}/, "UNTIL=#{stamp}")
    else
      "#{rule};UNTIL=#{stamp}"
    end
  end

  def strip_until(rrule)
    rrule.to_s.strip.gsub(/;UNTIL=\d{8}T\d{6}/, "").sub(/\AUNTIL=\d{8}T\d{6};?/, "")
  end

  # Published RRULE: keep an earlier explicit UNTIL, otherwise stop at the
  # group window. A missing notification date leaves the rule unchanged.
  def cap_rrule(rrule, endtime, notification_date)
    window = window_end(notification_date)
    return rrule.to_s.strip if window.nil?

    existing = until_date(rrule)
    return rrule.to_s.strip if existing && existing <= window

    with_until(rrule, until_stamp(window, endtime))
  end

  def rolling_until?(rrule, notification_date)
    window = window_end(notification_date)
    existing = until_date(rrule)
    !window.nil? && existing == window
  end

  # Rewrite a club file: store the notification date and move rolling UNTIL
  # values to the new window. Earlier explicit UNTIL values stay put.
  def apply_to_club_content(content, notification_date, previous_date: nil)
    date = parse_date(notification_date)
    raise ArgumentError, "notification date is required" unless date

    previous = parse_date(previous_date)
    previous ||= parse_date(content[/^#{FIELD}:\s*(\S+)/, 1])
    updated = upsert_field(content, date)
    refresh_rrules(updated, date, previous)
  end

  def upsert_field(content, date)
    line = "#{FIELD}: #{date.iso8601}"
    return content.sub(/^#{FIELD}:\s*.*$/, line) if content.match?(/^#{FIELD}:\s*/)

    if content.match?(/^group_id:\s*.*$/)
      content.sub(/^(group_id:\s*.*)$/, "\\1\n#{line}")
    elsif content.match?(/^based_in:\s*.*$/)
      content.sub(/^(based_in:\s*.*)$/, "\\1\n#{line}")
    else
      content.sub(/\A---\n/, "---\n#{line}\n")
    end
  end

  def refresh_rrules(content, notification_date, previous_date)
    window = window_end(notification_date)
    previous_window = window_end(previous_date)
    lines = content.lines
    index = 0

    while index < lines.length
      unless lines[index].match?(/^  recurring:\s*$/)
        index += 1
        next
      end

      index += 1
      while index < lines.length && !lines[index].match?(/^  [a-z]/) && !lines[index].match?(/^---\s*$/)
        start = index
        index += 1
        index += 1 while index < lines.length && !lines[index].match?(/^\s+-\s+/) && !lines[index].match?(/^  [a-z]/) && !lines[index].match?(/^---\s*$/)
        block = lines[start...index]
        endtime = block.filter_map { |line| line[/^\s+endtime:\s*['"]?(\d{3,4})['"]?\s*$/, 1] }.first

        block.map! do |line|
          match = line.match(/^(\s+rrule:\s*)(['"]?)(.*)\2\s*$/)
          next line unless match

          prefix, quote, rule = match[1], match[2], match[3]
          existing = until_date(rule)
          rolling = existing.nil? || existing > window || (previous_window && existing == previous_window)
          next line unless rolling

          capped = with_until(strip_until(rule), until_stamp(window, endtime))
          "#{prefix}#{quote}#{capped}#{quote}\n"
        end
        lines[start...index] = block
      end
    end

    lines.join
  end
end
