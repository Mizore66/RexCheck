# frozen_string_literal: true

# One-shot consumer for the Python Redis handoff test. Uses the test database.
pool_job = PoolIngestionJob.new
pool_job.perform
pool = Pool.find_by(pool_address: "HandoffPool111111111111111111111111", network_id: "solana")
abort "handoff pool missing" unless pool&.latest_scan

puts({
  pool_address: pool.pool_address,
  network_id: pool.network_id,
  observed_at: pool.latest_scan.observed_at.utc.iso8601,
  observation_clock: pool.latest_scan.observation_clock,
  volume_usd: pool.latest_scan.volume_usd.to_f
}.to_json)
