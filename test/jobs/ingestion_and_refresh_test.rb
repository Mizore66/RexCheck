# frozen_string_literal: true

require "test_helper"

class MemoryRedis
  def initialize(items = [])
    @items = items.dup
  end

  def lpop(_key)
    @items.shift
  end

  def llen(_key)
    @items.length
  end
end

class MemoryRedisPool
  def initialize(redis)
    @redis = redis
  end

  def with
    yield @redis
  end
end

class IngestionAndRefreshTest < ActiveSupport::TestCase
  setup do
    @previous_pool = PoolIngestionJob.redis_pool
    @previous_client = UpdateExistingPoolsJob.client
    ENV["DEXGUARD_USE_HEURISTIC_SCORE"] = "true"
  end

  teardown do
    PoolIngestionJob.redis_pool = @previous_pool
    UpdateExistingPoolsJob.client = @previous_client
  end

  test "a nested worker payload round trips into postgres with its observation time" do
    observed = Time.utc(2026, 6, 1, 12, 0, 0)
    payload = {
      network_id: "solana",
      pool_name: "SOL/USDC",
      pool_address: "SoLAcaseSensitive111",
      observed_at: observed.iso8601,
      observation_clock: "worker_fetch",
      attributes: {
        address: "SoLAcaseSensitive111",
        name: "SOL/USDC",
        reserve_in_usd: "80000000",
        volume_usd: { h24: "12000000", h1: "500" },
        pool_created_at: "2020-01-01T00:00:00Z",
        base_token: { address: "So11111111111111111111111111111111111111112" },
        quote_token: { address: "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v" }
      },
      relationships: { network: { data: { id: "solana" } } }
    }
    PoolIngestionJob.redis_pool = MemoryRedisPool.new(MemoryRedis.new([payload.to_json, "{"]))
    travel_to observed + 5.minutes do
      PoolIngestionJob.perform_now
    end

    pool = Pool.find_by!(network_id: "solana", pool_address: "SoLAcaseSensitive111")
    scan = pool.latest_scan
    assert_equal observed, scan.observed_at
    assert_equal observed + 5.minutes, scan.scanned_at
    assert_in_delta 12_000_000, scan.volume_usd.to_f, 0.01
    assert_in_delta 80_000_000, scan.reserve_in_usd.to_f, 0.01
    assert_equal "worker_fetch", scan.observation_clock
    assert_equal "So11111111111111111111111111111111111111112", pool.base_token_address
    assert_nil pool.base_token_symbol
    assert_nil pool.quote_token_symbol
  end

  test "worker symbols are stored and make the pool findable by token search" do
    observed = Time.utc(2026, 6, 1, 12, 0, 0)
    payload = {
      network_id: "eth",
      pool_name: "Fixture Fresh",
      pool_address: "0xfixturefresh000000000000000000000001",
      base_token_symbol: "FIX",
      quote_token_symbol: "USDC",
      observed_at: observed.iso8601,
      observation_clock: "worker_fetch",
      attributes: {
        address: "0xfixturefresh000000000000000000000001",
        name: "Fixture Fresh",
        reserve_in_usd: "75000",
        volume_usd: { h24: "500" },
        pool_created_at: "2020-01-01T00:00:00Z"
      }
    }
    PoolIngestionJob.redis_pool = MemoryRedisPool.new(MemoryRedis.new([payload.to_json]))
    PoolIngestionJob.perform_now
    pool = Pool.by_token_symbol("FIX").find_by!(network_id: "eth", pool_address: payload[:pool_address])
    assert_equal "FIX", pool.base_token_symbol
    assert_equal "USDC", pool.quote_token_symbol
  end

  test "refresh copies provider symbols without inventing a missing one" do
    pool = create_pool!(network: "eth", address: "0xrefreshsymbols")
    record_observation!(pool, observed_at: Time.utc(2026, 6, 1, 12, 0, 0), score: 80)
    result = GeckoTerminalClient::Result.new(
      ok: true,
      error: nil,
      http_status: 200,
      retry_after: nil,
      attributes: {
        reserve_in_usd: "75000",
        volume_usd: { h24: "10" },
        pool_created_at: "2020-01-01T00:00:00Z"
      },
      observed_at: Time.utc(2026, 6, 1, 12, 2, 0),
      base_token_symbol: "FIX",
      quote_token_symbol: nil
    )
    UpdateExistingPoolsJob.client = Struct.new(:result) { def fetch_pool(*) = result }.new(result)
    UpdateExistingPoolsJob.perform_now
    pool.reload
    assert_equal "FIX", pool.base_token_symbol
    assert_nil pool.quote_token_symbol
  end

  test "malformed json does not block the next valid observation" do
    observed = Time.utc(2026, 6, 1, 12, 0, 0)
    valid = {
      network_id: "eth",
      pool_address: "0xafterbad",
      observed_at: observed.iso8601,
      observation_clock: "worker_fetch",
      attributes: {
        address: "0xafterbad",
        reserve_in_usd: "25000",
        volume_usd: { h24: "100" }
      }
    }
    PoolIngestionJob.redis_pool = MemoryRedisPool.new(MemoryRedis.new(["{", valid.to_json]))
    PoolIngestionJob.perform_now
    assert Pool.find_by(network_id: "eth", pool_address: "0xafterbad")&.latest_scan
  end

  test "a queued message without observed_at is not stamped with processing time" do
    payload = {
      network_id: "eth",
      pool_address: "0xnotime",
      attributes: { address: "0xnotime", reserve_in_usd: "10", volume_usd: { h24: "10" } }
    }
    PoolIngestionJob.redis_pool = MemoryRedisPool.new(MemoryRedis.new([payload.to_json]))
    assert_no_difference("Pool.count") do
      PoolIngestionJob.perform_now
    end
  end

  test "a failed refresh does not move the observation time and a later success does" do
    pool = create_pool!(address: "0xrefresh")
    original = Time.utc(2026, 6, 1, 12, 0, 0)
    record_observation!(pool, observed_at: original, score: 90, reserve: 80_000)
    failure = GeckoTerminalClient::Result.new(ok: false, error: "http_5xx", http_status: 500, retry_after: nil, attributes: nil, observed_at: nil)
    UpdateExistingPoolsJob.client = Struct.new(:responses) { def fetch_pool(*) = responses.shift }.new([failure])

    travel_to original + 30 do
      UpdateExistingPoolsJob.perform_now
    end
    assert_equal original, pool.reload.latest_scan.observed_at
    assert_equal "http_5xx", pool.last_refresh_error

    success_at = original + 40
    success = GeckoTerminalClient::Result.new(
      ok: true,
      error: nil,
      http_status: 200,
      retry_after: nil,
      attributes: { reserve_in_usd: "80000", volume_usd: { h24: "1000" }, pool_created_at: "2020-01-01T00:00:00Z" },
      observed_at: success_at
    )
    UpdateExistingPoolsJob.client = Struct.new(:responses) { def fetch_pool(*) = responses.shift }.new([success])
    travel_to success_at do
      UpdateExistingPoolsJob.perform_now
    end
    assert_equal success_at, pool.reload.latest_scan.observed_at
    assert_equal "rails_fetch", pool.latest_scan.observation_clock
    assert_nil pool.last_refresh_error
  end

  test "429 then success records one new observation" do
    pool = create_pool!(address: "0xretry")
    record_observation!(pool, observed_at: Time.utc(2026, 6, 1, 12, 0, 0), score: 90, reserve: 80_000)
    limited = GeckoTerminalClient::Result.new(ok: false, error: "http_429", http_status: 429, retry_after: 0, attributes: nil, observed_at: nil)
    success_at = Time.utc(2026, 6, 1, 12, 1, 0)
    success = GeckoTerminalClient::Result.new(
      ok: true, error: nil, http_status: 200, retry_after: nil,
      attributes: { reserve_in_usd: 80_000, volume_usd: { h24: 50 }, pool_created_at: "2020-01-01T00:00:00Z" },
      observed_at: success_at
    )
    UpdateExistingPoolsJob.client = Struct.new(:responses) { def fetch_pool(*) = responses.shift }.new([limited, success])
    assert_difference -> { pool.pool_scans.count }, 1 do
      UpdateExistingPoolsJob.perform_now
    end
    assert_equal success_at, pool.reload.latest_scan.observed_at
  end

  test "bad payload and scoring failure leave the previous expiry alone" do
    pool = create_pool!(address: "0xbadrefresh")
    original = Time.utc(2026, 6, 1, 12, 0, 0)
    record_observation!(pool, observed_at: original, score: 90, reserve: 80_000)
    bad = GeckoTerminalClient::Result.new(
      ok: true, error: nil, http_status: 200, retry_after: nil,
      attributes: { reserve_in_usd: "nope", volume_usd: { h24: 1 } },
      observed_at: original + 20
    )
    UpdateExistingPoolsJob.client = Struct.new(:responses) { def fetch_pool(*) = responses.shift }.new([bad])
    UpdateExistingPoolsJob.perform_now
    assert_equal original, pool.reload.latest_scan.observed_at

    good = GeckoTerminalClient::Result.new(
      ok: true, error: nil, http_status: 200, retry_after: nil,
      attributes: { reserve_in_usd: 80_000, volume_usd: { h24: 10 }, pool_created_at: "2020-01-01T00:00:00Z" },
      observed_at: original + 25
    )
    UpdateExistingPoolsJob.client = Struct.new(:responses) { def fetch_pool(*) = responses.shift }.new([good])
    fake = Object.new
    fake.define_singleton_method(:call) { raise "model down" }
    original_new = RiskCalculator.method(:new)
    RiskCalculator.define_singleton_method(:new) { |*| fake }
    UpdateExistingPoolsJob.perform_now
    assert_equal original, pool.reload.latest_scan.observed_at
    assert_equal "scoring_failure", pool.last_refresh_error
  ensure
    RiskCalculator.define_singleton_method(:new, original_new) if defined?(original_new) && original_new
  end
end
