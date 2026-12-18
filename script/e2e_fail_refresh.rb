# frozen_string_literal: true

require_relative "main_fixture_runtime"
row = MainFixture.pool("fresh_eth")
pool = Pool.find_by!(network_id: row["network"], pool_address: row["address"])
before = pool.latest_scan.observed_at
pool.update!(last_refresh_error: "timeout", last_refresh_failed_at: Time.current)
puts({ observed_at: pool.reload.latest_scan.observed_at.utc.iso8601, unchanged: pool.latest_scan.observed_at == before }.to_json)
