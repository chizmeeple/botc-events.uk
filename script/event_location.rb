# frozen_string_literal: true

# Placeholder event `location` values for venues that are not confirmed yet.
module EventLocation
  UNCONFIRMED = %w[tba tbc].freeze
  UNCONFIRMED_LABEL = { "slug" => "venue-tbc", "label" => "Venue TBC" }.freeze

  module_function

  def unconfirmed?(value)
    value.is_a?(String) && UNCONFIRMED.include?(value.strip.downcase)
  end

  def normalise_unconfirmed(value)
    value.strip.downcase
  end
end
