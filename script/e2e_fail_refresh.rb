# frozen_string_literal: true

pool = Pool.find_by!(network_id: "eth", pool_address: "0xgolden00000000000000000000000000000001")
before = pool.latest_scan.observed_at
pool.update!(last_refresh_error: "timeout", last_refresh_failed_at: Time.current)
puts({ observed_at: pool.reload.latest_scan.observed_at.utc.iso8601, unchanged: pool.latest_scan.observed_at == before }.to_json)
