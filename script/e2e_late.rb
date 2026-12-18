# frozen_string_literal: true

require_relative "main_fixture_runtime"
row = MainFixture.pool("fresh_eth")
pool = Pool.find_by!(network_id: row["network"], pool_address: row["address"])
ObservationRecorder.record!(
  pool: pool,
  volume_usd: 1,
  reserve_in_usd: 1,
  health_score: 10,
  flags: ["critical_low_liquidity"],
  observed_at: MainFixture.time("late_observed_at"),
  observation_clock: "rails_fetch",
  processed_at: Time.current
)
puts "e2e late pointer #{pool.reload.latest_scan.observed_at.utc.iso8601}"
