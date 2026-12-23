# frozen_string_literal: true

require "test_helper"

class GoldenTimelineTest < ActionDispatch::IntegrationTest
  setup do
    @previous_ttl = ENV["REXCHECK_FRESHNESS_TTL_SECONDS"]
    ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = "120"
    @noon = Time.utc(2026, 6, 1, 12, 0, 0)
    @pool = create_pool!(
      network: "eth",
      address: "0xgolden",
      base_token_symbol: "GOLD",
      quote_token_symbol: "USDC",
      pool_name: "Golden"
    )
    record_observation!(@pool, observed_at: @noon, score: 88, volume: 500, reserve: 75_000, flags: [])
    @other = create_pool!(
      network: "solana",
      address: "0xgolden",
      base_token_symbol: "GOLD",
      quote_token_symbol: "USDC",
      pool_name: "Golden Sol"
    )
    record_observation!(@other, observed_at: @noon, score: 42, volume: 10, reserve: 100)
    @missing = create_pool!(
      network: "base",
      address: "0xgoldenmissing",
      base_token_symbol: "GOLD",
      quote_token_symbol: "USDC",
      pool_name: "Golden Missing"
    )
  end

  teardown do
    if @previous_ttl
      ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = @previous_ttl
    else
      ENV.delete("REXCHECK_FRESHNESS_TTL_SECONDS")
    end
  end

  test "12:00 observation is fresh at 12:01:59, stale at 12:02:00, and restored at 12:02:10" do
    travel_to Time.utc(2026, 6, 1, 12, 1, 59) do
      body = pool_status
      assert_equal "fresh", body["freshness"]
      assert_equal 88, body["health_score"]
      assert_equal "TRADE_WITH_CAUTION", body["recommendation"]
      get "/board"
      assert_match "Golden", response.body
      assert_match ">SAFE<", response.body
    end

    travel_to Time.utc(2026, 6, 1, 12, 2, 0) do
      failed = GeckoTerminalClient::Result.new(ok: false, error: "timeout", http_status: nil, retry_after: nil, attributes: nil, observed_at: nil)
      UpdateExistingPoolsJob.client = Struct.new(:responses) { def fetch_pool(*) = responses.shift }.new([failed, failed, failed])
      UpdateExistingPoolsJob.perform_now
      assert_equal @noon, @pool.reload.latest_scan.observed_at

      body = pool_status
      assert_equal "stale", body["freshness"]
      assert_nil body["health_score"]
      assert_nil body["recommendation"]
      assert_equal "2026-06-01T12:00:00Z", body["observed_at"]

      get "/api/v1/mcp/token_analysis", params: { symbol: "GOLD" }
      aggregate = JSON.parse(response.body)
      assert_equal 0, aggregate["eligible_count"]
      assert_nil aggregate["recommendation"]
      assert_includes %w[stale unavailable], aggregate["freshness"]

      get "/board"
      assert_match "STALE", response.body
      refute_match(/Golden[\s\S]{0,180}>SAFE</, response.body)
    end

    restored_at = Time.utc(2026, 6, 1, 12, 2, 10)
    travel_to restored_at do
      record_observation!(@pool, observed_at: restored_at, score: 88, volume: 500, reserve: 75_000, processed_at: restored_at)
      body = pool_status
      assert_equal "fresh", body["freshness"]
      assert_equal 88, body["health_score"]
      assert_equal "TRADE_WITH_CAUTION", body["recommendation"]
      assert_equal "2026-06-01T12:02:10Z", body["observed_at"]
    end

    late_at = Time.utc(2026, 6, 1, 12, 1, 0)
    record_observation!(@pool, observed_at: late_at, score: 10, volume: 1, reserve: 1, processed_at: restored_at + 5)
    assert_equal restored_at, @pool.reload.latest_scan.observed_at
    travel_to restored_at + 5 do
      body = pool_status
      assert_equal "fresh", body["freshness"]
      assert_equal 88, body["health_score"]
      assert_equal "2026-06-01T12:02:10Z", body["observed_at"]
    end
  ensure
    UpdateExistingPoolsJob.client = nil
  end

  def pool_status
    get "/api/v1/mcp/pool_status", params: { address: "0xgolden", network: "eth" }
    assert_response :success
    JSON.parse(response.body)
  end
end
