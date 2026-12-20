# frozen_string_literal: true

# Synthetic history for the alerts browser test: one pool with an hour of calm
# readings up to 12:01:00 UTC, on the e2e clock. Not market data.
require_relative "main_fixture_runtime"
require_relative "alert_fixture_runtime"

MainFixture.reset!
start = Time.utc(2026, 6, 1, 11, 1, 0)
13.times do |i|
  wobble = [ 0, 1, -1, 2, 0, -2, 1, 0, -1, 1, 2, 0, 1 ][i]
  AlertFixture.record(start + (i * 5).minutes,
                      price: 0.003120 + wobble * 0.000012,
                      reserve: 248_000 + wobble * 1_500,
                      score: 92)
end
puts "e2e alerts seeded"
