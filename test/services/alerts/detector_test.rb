# frozen_string_literal: true

require "test_helper"

# The rules on their own, with scans built in memory.
class AlertsDetectorTest < ActiveSupport::TestCase
  T = Time.utc(2026, 6, 1, 12, 0, 0)

  def scan(minutes_ago, **attrs)
    PoolScan.new({ id: SecureRandom.uuid, observed_at: T - minutes_ago.minutes, health_score: 90, reserve_in_usd: 100_000, price_usd: 1 }.merge(attrs))
  end

  def detect(current, history)
    Alerts::Detector.call(pool: Pool.new, scan: current, history: history)
  end

  def kinds(candidates)
    candidates.map(&:kind)
  end

  test "nothing without history" do
    assert_empty detect(scan(0, reserve_in_usd: 1), [])
  end

  test "steady readings raise nothing" do
    assert_empty detect(scan(0), [ scan(10), scan(5) ])
  end

  test "liquidity drop is measured from the peak in the window" do
    candidates = detect(scan(0, reserve_in_usd: 70_000), [ scan(30, reserve_in_usd: 100_000), scan(5, reserve_in_usd: 90_000) ])
    drop = candidates.find { |c| c.kind == "liquidity_drop" }
    assert_equal "warning", drop.severity
    assert_equal 30.0, drop.metrics[:drop_pct]
    assert_match "fell 30% from $100,000 to $70,000 in 30 minutes", drop.detail
  end

  test "a drop of half or more is critical" do
    drop = detect(scan(0, reserve_in_usd: 40_000), [ scan(5, reserve_in_usd: 100_000) ]).first
    assert_equal [ "liquidity_drop", "critical", "Liquidity pulled" ], [ drop.kind, drop.severity, drop.title ]
  end

  test "a peak outside the window is ignored" do
    assert_not_includes kinds(detect(scan(0, reserve_in_usd: 10_000), [ scan(90, reserve_in_usd: 100_000) ])), "liquidity_drop"
  end

  test "tiny pools are ignored" do
    assert_empty detect(scan(0, reserve_in_usd: 100, price_usd: 1), [ scan(5, reserve_in_usd: 4_000, price_usd: 1) ])
  end

  test "price crash from the window high" do
    move = detect(scan(0, price_usd: 0.5), [ scan(40, price_usd: 0.8), scan(20, price_usd: 1.0) ]).find { |c| c.kind == "price_move" }
    assert_equal "critical", move.severity
    assert_equal "down", move.metrics[:direction]
    assert_equal 50.0, move.metrics[:move_pct]
    assert_equal "Price crashing", move.title
  end

  test "price spike from the window low" do
    move = detect(scan(0, price_usd: 1.25), [ scan(20, price_usd: 1.0) ]).find { |c| c.kind == "price_move" }
    assert_equal [ "warning", "up", "Price spiking" ], [ move.severity, move.metrics[:direction], move.title ]
  end

  test "moves under the warning threshold are not alerts" do
    assert_empty detect(scan(0, price_usd: 1.15), [ scan(20, price_usd: 1.0) ])
  end

  test "went quiet fires on the transition from trading to none" do
    previous = scan(5, trades_m30: 8, trades_h24: 600)
    quiet = detect(scan(0, trades_m30: 0, trades_h24: 590), [ previous ]).find { |c| c.kind == "went_quiet" }
    assert_equal "warning", quiet.severity
    assert_match "about 25 trades an hour", quiet.detail
  end

  test "went quiet does not repeat while the pool stays quiet" do
    assert_empty detect(scan(0, trades_m30: 0, trades_h24: 600), [ scan(5, trades_m30: 0, trades_h24: 600) ])
  end

  test "went quiet ignores pools that rarely trade" do
    assert_empty detect(scan(0, trades_m30: 0, trades_h24: 100), [ scan(5, trades_m30: 3, trades_h24: 100) ])
  end

  test "health downgrade grades by the band it falls into" do
    warning = detect(scan(0, health_score: 70), [ scan(5, health_score: 90) ]).first
    assert_equal [ "health_downgrade", "warning", "Health score now WARNING" ], [ warning.kind, warning.severity, warning.title ]
    danger = detect(scan(0, health_score: 40), [ scan(5, health_score: 70) ]).first
    assert_equal "critical", danger.severity
    assert_empty detect(scan(0, health_score: 90), [ scan(5, health_score: 70) ])
  end

  test "thresholds come from config and can be tuned" do
    Alerts::Rules.override(liquidity_drop: { warning_drop_pct: 5 }) do
      assert_includes kinds(detect(scan(0, reserve_in_usd: 94_000), [ scan(5, reserve_in_usd: 100_000) ])), "liquidity_drop"
    end
    assert_empty detect(scan(0, reserve_in_usd: 94_000), [ scan(5, reserve_in_usd: 100_000) ])
  end

  test "history at or after the current reading is not used" do
    assert_empty detect(scan(0, reserve_in_usd: 10_000), [ scan(-5, reserve_in_usd: 100_000) ])
  end
end
