# frozen_string_literal: true

require_relative "main_fixture_runtime"
row = MainFixture.pool("same_address_solana")
pool = Pool.find_by!(network_id: row["network"], pool_address: row["address"])
puts "e2e staggered #{pool.latest_scan.observed_at.utc.iso8601}"
