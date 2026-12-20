# Synthetic demo rows for local review. They are not market observations.
# Run with: bundle exec rails db:seed

# db:prepare seeds a newly created database, and production runs db:prepare on
# every boot. Keep demo pools off the live dashboard unless asked for.
if Rails.env.production? && ENV["SEED_DEMO_DATA"] != "1"
  puts "Skipping synthetic demo seeds in production (set SEED_DEMO_DATA=1 to load them)."
  return
end

puts "Seeding synthetic demo data..."

demo_rows = [
  {
    network_id: "eth",
    pool_address: "0xseedfresh00000000000000000000000001",
    base_token_symbol: "SEED",
    quote_token_symbol: "USDC",
    volume: 500,
    reserve: 75_000,
    observed_at: Time.utc(2026, 6, 1, 12, 0, 0)
  },
  {
    network_id: "solana",
    pool_address: "0xseedfresh00000000000000000000000001",
    base_token_symbol: "SEED",
    quote_token_symbol: "USDC",
    volume: 40,
    reserve: 20_000,
    observed_at: Time.utc(2026, 6, 1, 12, 1, 0)
  },
  {
    network_id: "eth",
    pool_address: "0xseedstale00000000000000000000000001",
    base_token_symbol: "SEEDOLD",
    quote_token_symbol: "USDC",
    volume: 100,
    reserve: 80_000,
    observed_at: Time.utc(2026, 6, 1, 11, 0, 0)
  }
]

demo_rows.each do |data|
  pool = Pool.find_or_create_by_identity!(
    network_id: data[:network_id],
    pool_address: data[:pool_address],
    pool_name: "Demo #{data[:base_token_symbol]}",
    base_token_symbol: data[:base_token_symbol],
    quote_token_symbol: data[:quote_token_symbol]
  )
  pool.update!(
    pool_name: "Demo #{data[:base_token_symbol]}",
    base_token_symbol: data[:base_token_symbol],
    quote_token_symbol: data[:quote_token_symbol]
  )
  pool.update_column(:latest_scan_id, nil)
  pool.pool_scans.where(observation_clock: "demo_seed").delete_all
  gecko_attrs = {
    reserve_in_usd: data[:reserve],
    pool_created_at: Time.utc(2026, 1, 1),
    volume_usd: { h24: data[:volume].to_f, h1: data[:volume].to_f / 24.0 },
    base_token_price_usd: 1.0,
    quote_token_price_usd: 1.0
  }
  result = RiskCalculator.new(attributes: gecko_attrs).call
  ObservationRecorder.record!(
    pool: pool,
    volume_usd: data[:volume],
    reserve_in_usd: data[:reserve],
    health_score: result.health_score,
    flags: result.flags,
    observed_at: data[:observed_at],
    observation_clock: "demo_seed",
    processed_at: data[:observed_at]
  )
  puts "  seeded demo #{data[:network_id]} #{data[:pool_address]}"
end

Pool.find_or_create_by_identity!(
  network_id: "base",
  pool_address: "0xseednodata0000000000000000000000001",
  pool_name: "Demo missing",
  base_token_symbol: "SEED",
  quote_token_symbol: "USDC"
)
puts "Seed complete. Demo rows are synthetic and are not live recommendations."
