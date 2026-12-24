# frozen_string_literal: true

require_relative "event_source"

# Builds ICS DESCRIPTION text for club and special events.
module CalendarDescription
  DISCLAIMER = "Disclaimer: Signup and ticket links go to other websites we don't control, and we aren't responsible for their content. Please confirm details with the organisers and buy any tickets before travelling."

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

    signup = row["signup"].to_s.strip
    lines << signup unless signup.empty?

    page = page_url.to_s.strip
    lines << page unless page.empty?

    lines << EventSource.summary_line(row["source"], discord_link: discord_link)
    lines << "End time estimated" if end_time_missing
    lines
  end

  def build(row, page_url:, discord_link:, end_time_missing: false)
    (parts(row, page_url: page_url, discord_link: discord_link, end_time_missing: end_time_missing) + [DISCLAIMER]).join("\n")
  end
end
