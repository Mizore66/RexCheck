# frozen_string_literal: true

require "test_helper"

# Baseline defect: a days-old scan is still served as a current trade recommendation.
# Expected after the fix: current score and recommendation are suppressed.
class StaleObservationContractTest < ActionDispatch::IntegrationTest
  test "an old observation is not served as a current recommendation" do
    pool = Pool.create!(
      network_id: "eth",
      pool_address: "0xoldobservation000000000000000000000001",
      pool_name: "Old Observation"
    )
    scan = pool.pool_scans.create!(
      volume_usd: 2_500_000,
      reserve_in_usd: 150_000_000,
      health_score: 100,
      flags: [],
      scanned_at: 2.days.ago
    )
    pool.update!(latest_scan_id: scan.id)

    get "/api/v1/mcp/pool_status", params: { address: pool.pool_address, network: pool.network_id }

    assert_response :success
    body = JSON.parse(response.body)

    assert_includes %w[stale unavailable], body["freshness"]
    assert_nil body["health_score"]
    refute_equal "TRADE_WITH_CAUTION", body["recommendation"]
    refute_equal "SAFE", body["status"]
  end
end
