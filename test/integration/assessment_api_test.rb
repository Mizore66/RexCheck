# frozen_string_literal: true

require "test_helper"

class AssessmentApiTest < ActionDispatch::IntegrationTest
  setup do
    @previous_ttl = ENV["REXCHECK_FRESHNESS_TTL_SECONDS"]
    ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = "180"
    @observed = Time.utc(2026, 6, 1, 12, 0, 0)
    @pool = create_pool!(
      network: "eth",
      address: "0xapi",
      base_token_symbol: "USDC",
      quote_token_symbol: "WETH"
    )
    record_observation!(@pool, observed_at: @observed, score: 100, volume: 2_500_000, reserve: 150_000_000, flags: [])
    @other = create_pool!(
      network: "base",
      address: "0xapi",
      base_token_symbol: "USDC",
      quote_token_symbol: "WETH"
    )
    record_observation!(@other, observed_at: @observed, score: 40, volume: 10, reserve: 100, flags: ["critical_low_liquidity"])
  end

  teardown do
    if @previous_ttl
      ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = @previous_ttl
    else
      ENV.delete("REXCHECK_FRESHNESS_TTL_SECONDS")
    end
  end

  test "fresh pool status keeps the score contract and adds timing" do
    travel_to @observed + 60 do
      get "/api/v1/mcp/pool_status", params: { address: @pool.pool_address, network: "eth" }
    end
    assert_response :success
    assert_equal "no-store", response.headers["Cache-Control"]
    body = JSON.parse(response.body)
    assert_equal "fresh", body["freshness"]
    assert_equal "eth", body["network"]
    assert_equal "0xapi", body["pool_address"]
    assert_equal 100, body["health_score"]
    assert_equal "SAFE", body["status"]
    assert_equal "TRADE_WITH_CAUTION", body["recommendation"]
    assert_equal [], body["flags"]
    assert_match(/\A2026-06-01T12:00:00Z\z/, body["observed_at"])
    assert_match(/\A2026-06-01T12:03:00Z\z/, body["expires_at"])
    assert_match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/, body["server_time"])
    assert_nil body["historical"]
  end

  test "stale pool status suppresses the current recommendation" do
    travel_to @observed + 180 do
      get "/api/v1/mcp/pool_status", params: { address: @pool.pool_address, network: "eth" }
    end
    body = JSON.parse(response.body)
    assert_equal "stale", body["freshness"]
    assert_nil body["health_score"]
    assert_nil body["recommendation"]
    assert_equal "UNKNOWN", body["status"]
    assert_equal [], body["flags"]
    assert_equal "last_valid_observation", body.dig("historical", "label")
    assert_equal 100, body.dig("historical", "health_score")
    assert_equal "2026-06-01T12:00:00Z", body["observed_at"]
  end

  test "a known pool without an observation is not a 404 and has no invented score" do
    empty = create_pool!(network: "solana", address: "NoData111111111111111111111111111111")
    get "/api/v1/mcp/pool_status", params: { address: empty.pool_address, network: "solana" }
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "unavailable", body["freshness"]
    assert_nil body["health_score"]
    assert_nil body["observed_at"]
    assert_equal "NO_DATA_AVAILABLE", body["recommendation"]
    assert_equal "UNKNOWN", body["status"]
  end

  test "missing parameters are 400 and an unknown pool is 404" do
    get "/api/v1/mcp/pool_status", params: { address: "0xapi" }
    assert_response :bad_request
    get "/api/v1/mcp/pool_status", params: { address: "0xmissing", network: "eth" }
    assert_response :not_found
    body = JSON.parse(response.body)
    assert_equal "Pool not found", body["error"]
  end

  test "the same address on another network is a different assessment" do
    travel_to @observed + 10 do
      get "/api/v1/mcp/pool_status", params: { address: "0xapi", network: "base" }
    end
    body = JSON.parse(response.body)
    assert_equal "base", body["network"]
    assert_equal 40, body["health_score"]
    assert_equal "DANGER", body["status"]
  end

  test "token json and html share fresh pools only" do
    stale = create_pool!(network: "optimism", address: "0xstalepool", base_token_symbol: "USDC", quote_token_symbol: "WETH")
    record_observation!(stale, observed_at: @observed - 1.hour, score: 10, reserve: 100)
    missing = create_pool!(network: "arbitrum", address: "0xemptypool", base_token_symbol: "USDC", quote_token_symbol: "WETH")

    travel_to @observed + 30 do
      get "/api/v1/mcp/token_analysis", params: { symbol: "usdc" }
      @json = JSON.parse(response.body)
      get "/analyze", params: { symbol: "USDC" }
    end

    assert_equal "partial", @json["freshness"]
    assert_equal "partial", @json["coverage"]
    assert_equal "symbol_search", @json["match"]
    assert_operator @json["eligible_count"], :>=, 1
    assert_operator @json["excluded_count"], :>=, 2
    assert_nil @json["pools"].find { |pool| pool["pool_address"] == missing.pool_address }["health_score"]
    refute_equal "DO_NOT_TRADE", @json["recommendation"]
    assert_includes @json["networks"], "eth"
    refute_includes @json["networks"], "optimism"
    assert_match "Partial coverage", response.body
    assert_match @json["recommendation"].tr("_", " "), response.body
  end

  test "an all stale symbol is not a computed rating" do
    lonely = create_pool!(network: "eth", address: "0xonlystale", base_token_symbol: "ONLYSTALE", quote_token_symbol: "USDC")
    record_observation!(lonely, observed_at: @observed - 1.day, score: 95, reserve: 80_000)
    travel_to @observed do
      get "/api/v1/mcp/token_analysis", params: { symbol: "ONLYSTALE" }
    end
    body = JSON.parse(response.body)
    assert_equal "stale", body["freshness"]
    assert_equal 0, body["eligible_count"]
    assert_nil body["avg_health_score"]
    assert_nil body["recommendation"]
    assert_equal "UNKNOWN", body["overall_status"]
  end

  test "unknown symbols are 404 and a missing symbol is 400" do
    get "/api/v1/mcp/token_analysis"
    assert_response :bad_request
    get "/api/v1/mcp/token_analysis", params: { symbol: "NOTREAL" }
    assert_response :not_found
  end

  test "list tokens filters by network in one read of the pool table" do
    queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql].to_s
      next if payload[:name] == "SCHEMA" || sql.match?(/SCHEMA|TRANSACTION|BEGIN|COMMIT|ROLLBACK/)
      queries << sql
    end
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      get "/api/v1/mcp/list_tokens", params: { network: "eth" }
    end
    body = JSON.parse(response.body)
    assert_equal "symbol_search", body["match"]
    assert body["tokens"].all? { |token| token["networks"] == ["eth"] }
    pool_reads = queries.count { |sql| sql.include?("FROM \"pools\"") || sql.include?("FROM pools") }
    assert_operator pool_reads, :<=, 2
  end
end
