# frozen_string_literal: true

# Resets the synthetic golden pools. Observation times are absolute UTC values.
observed = Time.utc(2026, 6, 1, 12, 0, 0)

def reset_pool(network:, address:, name:, symbol:, score:, reserve:, observed_at:)
  pool = Pool.find_or_create_by_identity!(
    network_id: network,
    pool_address: address,
    pool_name: name,
    base_token_symbol: symbol,
    quote_token_symbol: "USDC"
  )
  pool.pool_scans.delete_all
  pool.update!(latest_scan_id: nil, last_refresh_error: nil, last_refresh_failed_at: nil)
  return pool if score.nil?

  ObservationRecorder.record!(
    pool: pool,
    volume_usd: 500,
    reserve_in_usd: reserve,
    health_score: score,
    flags: [],
    observed_at: observed_at,
    observation_clock: "rails_fetch",
    processed_at: observed_at
  )
  pool
end

reset_pool(network: "eth", address: "0xgolden00000000000000000000000000000001", name: "Golden", symbol: "GOLD", score: 88, reserve: 75_000, observed_at: observed)
reset_pool(network: "solana", address: "0xgolden00000000000000000000000000000001", name: "Golden Sol", symbol: "GOLD", score: 42, reserve: 100, observed_at: observed)
reset_pool(network: "base", address: "0xgoldenmissing000000000000000000000001", name: "Golden Missing", symbol: "GOLD", score: nil, reserve: nil, observed_at: nil)
puts "e2e reset"
