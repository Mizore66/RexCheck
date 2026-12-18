# frozen_string_literal: true

require "test_helper"

class MainFixturesTest < ActiveSupport::TestCase
  setup do
    @previous_ttl = ENV["REXCHECK_FRESHNESS_TTL_SECONDS"]
    ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = "120"
    @data = JSON.parse(Rails.root.join("test/fixtures/main_fixtures.json").read)
    @open = Time.iso8601(@data.dig("times", "open"))
  end

  teardown do
    if @previous_ttl
      ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = @previous_ttl
    else
      ENV.delete("REXCHECK_FRESHNESS_TTL_SECONDS")
    end
  end

  test "the same synthetic address on two networks stays two pools" do
    eth = @data.dig("pools", "fresh_eth")
    sol = @data.dig("pools", "same_address_solana")
    assert_equal eth["address"], sol["address"]
    refute_equal eth["network"], sol["network"]
    left = create_pool!(network: eth["network"], address: eth["address"], base_token_symbol: eth["base_token_symbol"], quote_token_symbol: eth["quote_token_symbol"])
    right = create_pool!(network: sol["network"], address: sol["address"], base_token_symbol: sol["base_token_symbol"], quote_token_symbol: sol["quote_token_symbol"])
    refute_equal left.id, right.id
  end

  test "a stale fixture keeps its observation time and has no trade recommendation" do
    row = @data.dig("pools", "stale")
    pool = create_pool!(network: row["network"], address: row["address"], base_token_symbol: row["base_token_symbol"], quote_token_symbol: row["quote_token_symbol"])
    record_observation!(pool, observed_at: Time.iso8601(row["observed_at"]), score: row["score"], clock: row["observation_clock"])
    assessment = PoolAssessment.for_pool(pool.reload, at: @open)
    assert assessment.stale?
    assert_nil assessment.health_score
    assert_nil assessment.recommendation
    assert_equal Time.iso8601(row["observed_at"]), assessment.observed_at
  end

  test "demo seed data is not a live recommendation" do
    row = @data.dig("pools", "demo")
    pool = create_pool!(network: row["network"], address: row["address"], base_token_symbol: row["base_token_symbol"], quote_token_symbol: row["quote_token_symbol"], pool_name: row["name"])
    record_observation!(pool, observed_at: Time.iso8601(row["observed_at"]), score: row["score"], reserve: row["reserve"], volume: row["volume"], clock: "demo_seed")
    assessment = PoolAssessment.for_pool(pool.reload, at: @open)
    assert assessment.fresh?
    assert_nil assessment.recommendation
    assert_equal "demo_seed", assessment.observation_clock
  end
end
