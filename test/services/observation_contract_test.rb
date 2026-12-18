# frozen_string_literal: true

require "test_helper"

class ObservationContractTest < ActiveSupport::TestCase
  setup do
    @at = Time.utc(2026, 6, 1, 12, 0, 0)
  end

  test "missing reserve is rejected and zero reserve is kept" do
    missing = ObservationValidator.validate({ volume_usd: { h24: 1 } }, observed_at: @at.iso8601, observation_clock: "worker_fetch", at: @at)
    zero = ObservationValidator.validate({ reserve_in_usd: "0", volume_usd: { h24: "0" } }, observed_at: @at.iso8601, observation_clock: "worker_fetch", at: @at)
    refute missing.ok
    assert_equal "invalid_reserve", missing.error
    assert zero.ok
    assert_equal 0.0, zero.reserve_in_usd
    assert_equal 0.0, zero.volume_usd
  end

  test "non finite and blank market data are rejected" do
    ["NaN", "Infinity", "", -1, nil].each do |reserve|
      result = ObservationValidator.validate({ reserve_in_usd: reserve, volume_usd: { h24: 1 } }, observed_at: @at.iso8601, observation_clock: "worker_fetch", at: @at)
      refute result.ok, "expected rejection for #{reserve.inspect}"
    end
  end

  test "future observations past skew are rejected and the boundary is accepted" do
    boundary = @at + PoolAssessment.clock_skew_seconds
    accepted = ObservationValidator.validate({ reserve_in_usd: 1, volume_usd: 1 }, observed_at: boundary.iso8601, observation_clock: "rails_fetch", at: @at)
    rejected = ObservationValidator.validate({ reserve_in_usd: 1, volume_usd: 1 }, observed_at: (boundary + 1).iso8601, observation_clock: "rails_fetch", at: @at)
    assert accepted.ok
    refute rejected.ok
    assert_equal "implausible_future_observed_at", rejected.error
  end

  test "missing observed_at is rejected" do
    result = ObservationValidator.validate({ reserve_in_usd: 1, volume_usd: 1 }, observed_at: nil, observation_clock: "worker_fetch", at: @at)
    refute result.ok
    assert_equal "missing_observed_at", result.error
  end

  test "replaying one observation five times keeps a single row" do
    pool = create_pool!(address: "0xreplay")
    5.times do
      outcome = record_observation!(pool, observed_at: @at, score: 88)
      assert_includes [:created, :replay], outcome.status
    end
    assert_equal 1, pool.pool_scans.count
    assert_equal 1, pool.pool_scans.where(observed_at: @at).count
  end

  test "a later unchanged observation restores freshness" do
    pool = create_pool!(address: "0xrestore")
    record_observation!(pool, observed_at: @at, score: 77, volume: 10, reserve: 20_000)
    travel_to @at + 10.minutes do
      outcome = record_observation!(pool, observed_at: Time.current, score: 77, volume: 10, reserve: 20_000, processed_at: Time.current)
      assert_equal :created, outcome.status
      assessment = PoolAssessment.for_pool(pool.reload, at: Time.current)
      assert assessment.fresh?
      assert_equal 77, assessment.health_score
    end
  end

  test "an invalid score does not erase the last valid observation" do
    pool = create_pool!(address: "0xkeep")
    record_observation!(pool, observed_at: @at, score: 82)
    outcome = ObservationRecorder.record!(
      pool: pool,
      volume_usd: 1,
      reserve_in_usd: 1,
      health_score: Float::NAN,
      flags: [],
      observed_at: @at + 30,
      observation_clock: "worker_fetch"
    )
    assert_equal :rejected, outcome.status
    assert_equal @at, pool.reload.latest_scan.observed_at
    assert_equal 82, pool.latest_scan.health_score
  end

  test "a delayed older observation does not become latest" do
    pool = create_pool!(address: "0xdelay")
    record_observation!(pool, observed_at: @at + 60, score: 91)
    outcome = record_observation!(pool, observed_at: @at, score: 10, processed_at: @at + 120)
    assert_equal :ignored_late, outcome.status
    assert_equal @at + 60, pool.reload.latest_scan.observed_at
    assert_equal 91, pool.latest_scan.health_score
  end

  test "equal observation times keep the later created row" do
    pool = create_pool!(address: "0xtie")
    first = pool.pool_scans.create!(volume_usd: 1, reserve_in_usd: 20_000, health_score: 60, flags: [], scanned_at: @at, observed_at: @at, observation_clock: "worker_fetch", created_at: @at, updated_at: @at)
    second = pool.pool_scans.create!(volume_usd: 1, reserve_in_usd: 20_000, health_score: 70, flags: [], scanned_at: @at, observed_at: @at, observation_clock: "worker_fetch", created_at: @at + 1, updated_at: @at + 1)
    assert_equal second.id, pool.reload.latest_scan_id
    PoolScan.promote_latest!(pool, first)
    assert_equal second.id, pool.reload.latest_scan_id
  end

  test "a rolled back write does not move the pointer" do
    pool = create_pool!(address: "0xrollback")
    assert_raises(RuntimeError) do
      Pool.transaction do
        record_observation!(pool, observed_at: @at, score: 90)
        raise "boom"
      end
    end
    assert_equal 0, pool.pool_scans.count
    assert_nil pool.reload.latest_scan_id
  end

  test "a scan cannot point at a different pool" do
    left = create_pool!(network: "eth", address: "SameAddr")
    right = create_pool!(network: "solana", address: "SameAddr")
    record_observation!(left, observed_at: @at, score: 90)
    assert_equal left.id, left.reload.latest_scan.pool_id
    assert_nil right.reload.latest_scan_id
  end
end
