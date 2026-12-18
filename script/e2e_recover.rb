# frozen_string_literal: true

pool = Pool.find_by!(network_id: "eth", pool_address: "0xgolden00000000000000000000000000000001")
observed = Time.utc(2026, 6, 1, 12, 2, 10)
ObservationRecorder.record!(
  pool: pool,
  volume_usd: 500,
  reserve_in_usd: 75_000,
  health_score: 88,
  flags: [],
  observed_at: observed,
  observation_clock: "rails_fetch",
  processed_at: Time.current
)
puts "e2e recovered #{pool.reload.latest_scan.observed_at.utc.iso8601}"
