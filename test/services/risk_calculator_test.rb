# frozen_string_literal: true

require "test_helper"

class RiskCalculatorTest < ActiveSupport::TestCase
  setup do
    @previous = ENV["DEXGUARD_USE_HEURISTIC_SCORE"]
    ENV["DEXGUARD_USE_HEURISTIC_SCORE"] = "true"
  end

  teardown do
    if @previous.nil?
      ENV.delete("DEXGUARD_USE_HEURISTIC_SCORE")
    else
      ENV["DEXGUARD_USE_HEURISTIC_SCORE"] = @previous
    end
  end

  test "status bands stay 0 49 danger, 50 79 warning, 80 100 safe" do
    {
      0 => ["DANGER", "DO_NOT_TRADE"],
      49 => ["DANGER", "DO_NOT_TRADE"],
      50 => ["WARNING", "MONITOR_CLOSELY"],
      79 => ["WARNING", "MONITOR_CLOSELY"],
      80 => ["SAFE", "TRADE_WITH_CAUTION"],
      100 => ["SAFE", "TRADE_WITH_CAUTION"]
    }.each do |score, (status, recommendation)|
      assert_equal status, PoolAssessment.band_status(score), "band for #{score}"
      assert_equal recommendation, PoolAssessment.recommendation_for(status)
    end
  end

  test "heuristic penalties are unchanged for the documented inputs" do
    healthy = calculate(reserve: 50_000, volume: 1_000, created_at: 2.days.ago)
    assert_equal 100, healthy.health_score
    assert_equal "SAFE", healthy.status
    assert_equal [], healthy.flags

    thin = calculate(reserve: 9_999, volume: 100, created_at: 2.days.ago)
    assert_equal 50, thin.health_score
    assert_equal "WARNING", thin.status
    assert_includes thin.flags, "critical_low_liquidity"

    wash = calculate(reserve: 1_000, volume: 20_000, created_at: 2.days.ago)
    assert_equal 20, wash.health_score
    assert_equal "DANGER", wash.status
    assert_includes wash.flags, "wash_trading_suspected"

    new_pool = calculate(reserve: 50_000, volume: 100, created_at: 30.minutes.ago)
    assert_equal 90, new_pool.health_score
    assert_includes new_pool.flags, "unseasoned_pool"
  end

  test "model output uses the same recommendation bands" do
    predictor = Object.new
    predictor.define_singleton_method(:available?) { true }
    predictor.define_singleton_method(:predict_safe_probability) { |_features| 0.5 }
    ENV["DEXGUARD_USE_HEURISTIC_SCORE"] = "false"

    original_feature = DexguardFeatureBuilder.method(:feature_vector)
    original_instance = DexguardMlPredictor.method(:instance)
    DexguardFeatureBuilder.define_singleton_method(:feature_vector) { |*| [0.0] }
    DexguardMlPredictor.define_singleton_method(:instance) { predictor }
    result = RiskCalculator.new(attributes: { reserve_in_usd: 50_000, volume_usd: { h24: 1_000 } }).call
    assert_equal 50, result.health_score
    assert_equal "WARNING", result.status
    assert_equal "MONITOR_CLOSELY", result.recommendation
  ensure
    DexguardFeatureBuilder.define_singleton_method(:feature_vector, original_feature) if defined?(original_feature) && original_feature
    DexguardMlPredictor.define_singleton_method(:instance, original_instance) if defined?(original_instance) && original_instance
  end

  def calculate(reserve:, volume:, created_at:)
    RiskCalculator.new(
      attributes: {
        reserve_in_usd: reserve,
        volume_usd: { h24: volume, h1: volume / 24.0 },
        pool_created_at: created_at.utc.iso8601
      }
    ).call
  end
end
