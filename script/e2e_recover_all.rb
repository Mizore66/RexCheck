# frozen_string_literal: true

# Fresh observations for every golden pool, including the one that had no scan.
observed = Time.utc(2026, 6, 1, 12, 3, 10)
rows = [
  ["eth", "0xgolden00000000000000000000000000000001", 88, 75_000],
  ["solana", "0xgolden00000000000000000000000000000001", 80, 20_000],
  ["base", "0xgoldenmissing000000000000000000000001", 90, 30_000]
]
rows.each do |network, address, score, reserve|
  pool = Pool.find_by!(network_id: network, pool_address: address)
  ObservationRecorder.record!(
    pool: pool,
    volume_usd: 500,
    reserve_in_usd: reserve,
    health_score: score,
    flags: [],
    observed_at: observed,
    observation_clock: "rails_fetch",
    processed_at: observed
  )
end
puts "e2e recovered all"
