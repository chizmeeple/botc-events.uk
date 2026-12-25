# frozen_string_literal: true

# Optional per-event `source` flag. Existing events omit it and are treated as
# implicit "unknown". New 2027 listings should set one of VALID_SOURCES.
module EventSource
  VALID_SOURCES = %w[google-form discord-channel github-update other].freeze
  IMPLICIT_UNKNOWN = "unknown"
  REPO_URL = "https://github.com/chizmeeple/botc-events.uk/"
  DEFAULT_DISCORD_LINK = "https://discord.gg/PUTkJXwUJY"

  module_function

  def normalise(value)
    text = value.to_s.strip
    return IMPLICIT_UNKNOWN if text.empty?

    text
  end

  def valid?(value)
    text = value.to_s.strip
    text.empty? || VALID_SOURCES.include?(text)
  end

  def known?(value)
    VALID_SOURCES.include?(value.to_s.strip)
  end

  def discord_link_from_config(root)
    path = File.join(root, "_config.yml")
    return DEFAULT_DISCORD_LINK unless File.exist?(path)

    require "yaml"
    data = YAML.safe_load(File.read(path))
    link = data.is_a?(Hash) ? data["discord_link"].to_s.strip : ""
    link.empty? ? DEFAULT_DISCORD_LINK : link
  rescue StandardError
    DEFAULT_DISCORD_LINK
  end

  UNKNOWN_NO_DISCORD = "Event information source not specified."

  def unknown_summary_line(club_discord)
    link = club_discord.to_s.strip
    return UNKNOWN_NO_DISCORD if link.empty?

    "Event information source not specified; this usually means it was posted in this Discord server: #{link}"
  end

  # One-line ICS summary of where the listing came from.
  # club_discord is the group invite/server URL. It is used only for unknown
  # sources, and is never replaced with the site-wide Discord link.
  def summary_line(value, discord_link: DEFAULT_DISCORD_LINK, club_discord: nil)
    source = normalise(value)
    discord = discord_link.to_s.strip
    discord = DEFAULT_DISCORD_LINK if discord.empty?

    case source
    when "google-form"
      "Shared via the BOTC UK Events Discord Google Form: #{discord}"
    when "discord-channel"
      "Shared in the BOTC UK Events Discord server: #{discord}"
    when "github-update"
      "Submitted via GitHub: #{REPO_URL}"
    when "other"
      "Event information source: other."
    else
      unknown_summary_line(club_discord)
    end
  end
end
