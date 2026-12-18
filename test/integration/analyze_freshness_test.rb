# frozen_string_literal: true

require "test_helper"

class AnalyzeFreshnessTest < ActionDispatch::IntegrationTest
  setup do
    @previous_ttl = ENV["REXCHECK_FRESHNESS_TTL_SECONDS"]
    ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = "120"
    @observed = Time.utc(2026, 6, 1, 12, 0, 0)
    @eth = create_pool!(network: "eth", address: "0xgold", base_token_symbol: "GOLD", quote_token_symbol: "USDC", pool_name: "Gold Eth")
    @sol = create_pool!(network: "solana", address: "0xgold", base_token_symbol: "GOLD", quote_token_symbol: "USDC", pool_name: "Gold Sol")
    record_observation!(@eth, observed_at: @observed, score: 88, reserve: 75_000)
    record_observation!(@sol, observed_at: @observed + 60, score: 80, reserve: 20_000)
    create_pool!(network: "base", address: "0xgoldmissing", base_token_symbol: "GOLD", quote_token_symbol: "USDC", pool_name: "Gold Missing")
  end

  teardown do
    if @previous_ttl
      ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = @previous_ttl
    else
      ENV.delete("REXCHECK_FRESHNESS_TTL_SECONDS")
    end
  end

  test "token page carries expiry metadata for an open page to recompute" do
    travel_to @observed + 90 do
      get "/analyze", params: { symbol: "GOLD" }
    end
    assert_response :success
    assert_includes response.body, 'data-controller="freshness"'
    assert_includes response.body, 'data-token-summary'
    assert_includes response.body, 'data-token-pool'
    assert_includes response.body, 'data-expires-at="2026-06-01T12:02:00Z"'
    assert_includes response.body, 'data-expires-at="2026-06-01T12:03:00Z"'
    assert_includes response.body, "Partial coverage"
    assert_includes response.body, "turbo-cable-stream-source"
  end
end
