# frozen_string_literal: true

# Moves the Solana golden pool later than the Ethereum one so a token page
# can be partial after the Ethereum observation expires.
pool = Pool.find_by!(network_id: "solana", pool_address: "0xgolden00000000000000000000000000000001")
observed = Time.utc(2026, 6, 1, 12, 1, 0)
ObservationRecorder.record!(
  pool: pool,
  volume_usd: 40,
  reserve_in_usd: 20_000,
  health_score: 80,
  flags: [],
  observed_at: observed,
  observation_clock: "rails_fetch",
  processed_at: observed
)
puts "e2e staggered #{pool.reload.latest_scan.observed_at.utc.iso8601}"
