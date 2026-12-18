# frozen_string_literal: true

pool = Pool.find_by!(network_id: "eth", pool_address: "0xgolden00000000000000000000000000000001")
ObservationRecorder.record!(
  pool: pool,
  volume_usd: 1,
  reserve_in_usd: 1,
  health_score: 10,
  flags: ["critical_low_liquidity"],
  observed_at: Time.utc(2026, 6, 1, 12, 1, 0),
  observation_clock: "rails_fetch",
  processed_at: Time.current
)
puts "e2e late pointer #{pool.reload.latest_scan.observed_at.utc.iso8601}"
