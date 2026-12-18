# frozen_string_literal: true

require "test_helper"

class PoolAssessmentTest < ActiveSupport::TestCase
  setup do
    @previous_ttl = ENV["REXCHECK_FRESHNESS_TTL_SECONDS"]
    ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = "180"
    @pool = create_pool!(address: "0xassess")
    @observed = Time.utc(2026, 6, 1, 12, 0, 0)
    record_observation!(@pool, observed_at: @observed, score: 0, volume: 0, reserve: 20_000)
    @pool.reload
  end

  teardown do
    restore_ttl(@previous_ttl)
  end

  test "before expiry a zero score and zero volume stay current" do
    assessment = PoolAssessment.for_pool(@pool, at: @observed + 179)
    assert assessment.fresh?
    assert_equal 0, assessment.health_score
    assert_equal 0, assessment.volume_usd.to_f
    assert_equal "DANGER", assessment.status
    assert_equal "DO_NOT_TRADE", assessment.recommendation
    assert_nil assessment.historical
  end

  test "one second before expiry is fresh" do
    assessment = PoolAssessment.for_pool(@pool, at: @observed + 179)
    assert_equal "fresh", assessment.freshness
    assert_equal @observed + 180, assessment.expires_at
  end

  test "exactly at expiry the current score and recommendation are suppressed" do
    assessment = PoolAssessment.for_pool(@pool, at: @observed + 180)
    assert assessment.stale?
    assert_nil assessment.health_score
    assert_nil assessment.recommendation
    assert_equal "UNKNOWN", assessment.status
    assert_equal [], assessment.flags
    assert_equal "last_valid_observation", assessment.historical[:label]
    assert_equal 0, assessment.historical[:health_score]
    assert_equal @observed, assessment.observed_at
  end

  test "after expiry stays stale without moving the observation time" do
    assessment = PoolAssessment.for_pool(@pool, at: @observed + 181)
    assert_equal "stale", assessment.freshness
    assert_equal @observed, assessment.observed_at
  end

  test "clock skew boundary accepts an observation five seconds ahead" do
    skewed = create_pool!(address: "0xskew")
    observed = Time.utc(2026, 6, 1, 12, 0, 5)
    record_observation!(skewed, observed_at: observed, score: 80)
    assessment = PoolAssessment.for_pool(skewed.reload, at: Time.utc(2026, 6, 1, 12, 0, 0))
    assert assessment.fresh?
    assert_equal 80, assessment.health_score
  end

  test "one second past clock skew is not fresh" do
    skewed = create_pool!(address: "0xskew2")
    observed = Time.utc(2026, 6, 1, 12, 0, 6)
    record_observation!(skewed, observed_at: observed, score: 80, processed_at: observed)
    assessment = PoolAssessment.for_pool(skewed.reload, at: Time.utc(2026, 6, 1, 12, 0, 0))
    assert assessment.unavailable?
    assert_nil assessment.health_score
    assert_equal "NO_DATA_AVAILABLE", assessment.recommendation
  end

  test "a legacy scan without observed_at is unavailable and is not score zero" do
    legacy = create_pool!(address: "0xlegacy")
    scan = legacy.pool_scans.create!(health_score: 100, volume_usd: 10, reserve_in_usd: 10, flags: [], scanned_at: 2.days.ago)
    legacy.update!(latest_scan_id: scan.id)
    assessment = PoolAssessment.for_pool(legacy.reload, at: Time.utc(2026, 6, 1, 12, 0, 0))
    assert_equal "unavailable", assessment.freshness
    assert_nil assessment.health_score
    assert_nil assessment.observed_at
    assert_equal "NO_DATA_AVAILABLE", assessment.recommendation
  end

  test "status counts place each pool in one bucket" do
    stale = create_pool!(address: "0xcountstale")
    record_observation!(stale, observed_at: @observed - 1.hour, score: 90)
    missing = create_pool!(address: "0xcountmissing")
    counts = PoolAssessment.status_counts(at: @observed + 10)
    assert_equal 1, counts[:manifest].count { |row| row[:key] == @pool.identity_key }
    assert_equal 1, counts[:manifest].count { |row| row[:key] == stale.identity_key }
    assert_equal 1, counts[:manifest].count { |row| row[:key] == missing.identity_key }
    fresh_keys = counts[:manifest].select { |row| row[:freshness] == "fresh" }.map { |row| row[:key] }
    assert_includes fresh_keys, @pool.identity_key
    assert_equal counts[:fresh_count] + counts[:stale_count] + counts[:unavailable_count], counts[:total_pools]
  end

  def restore_ttl(previous)
    if previous
      ENV["REXCHECK_FRESHNESS_TTL_SECONDS"] = previous
    else
      ENV.delete("REXCHECK_FRESHNESS_TTL_SECONDS")
    end
  end
end
