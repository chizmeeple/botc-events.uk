# frozen_string_literal: true

require_relative "event_source"
require_relative "event_location"

# Builds ICS DESCRIPTION text for club and special events.
module CalendarDescription
  DISCLAIMER = "Disclaimer: Signup and ticket links go to other websites we don't control, and we aren't responsible for their content. Please confirm details with the organisers and buy any tickets before travelling."
  UNCONFIRMED_VENUE = "NOTE: the venue for this event has not yet been confirmed."
  MANAGED_BY = "This event is automatically managed by botc-events.uk"

  module_function

  def listing_text(row)
    description = row["description"].to_s.strip
    return description unless description.empty?

    eventname = row["eventname"].to_s.strip
    return eventname unless eventname.empty?

    row["club_name"].to_s.strip
  end

  def parts(row, page_url:, discord_link:, end_time_missing: false)
    lines = []
    text = listing_text(row)
    lines << text unless text.empty?

    link_lines = []
    signup = row["signup"].to_s.strip
    link_lines << "Event sign-up: #{signup}" unless signup.empty?

    page = page_url.to_s.strip
    link_lines << "More information: #{page}" unless page.empty?

    unless link_lines.empty?
      lines << "" unless lines.empty?
      lines.concat(link_lines)
    end

    if EventLocation.unconfirmed?(row["location"])
      lines << "" unless lines.empty?
      lines << UNCONFIRMED_VENUE
    end

    if end_time_missing
      lines << "" unless lines.empty?
      lines << "End time estimated"
    end
    lines
  end

  def build(row, page_url:, discord_link:, end_time_missing: false)
    source_line = EventSource.summary_line(row["source"], discord_link: discord_link)
    body = parts(row, page_url: page_url, discord_link: discord_link, end_time_missing: end_time_missing)
    (body + ["", DISCLAIMER, "", source_line, "", MANAGED_BY]).join("\n")
  end
end
